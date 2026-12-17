//! The COM objects: thumbnail provider, preview handler, class factory and
//! the per-user registration.

#![allow(non_snake_case)]

use std::cell::{Cell, RefCell};
use std::ffi::c_void;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::time::Duration;

use windows::core::*;
use windows::Win32::Foundation::*;
use windows::Win32::Graphics::Gdi::*;
use windows::Win32::System::Com::*;
use windows::Win32::System::LibraryLoader::GetModuleFileNameW;
use windows::Win32::System::Ole::*;
use windows::Win32::System::Registry::*;
use windows::Win32::UI::Shell::PropertiesSystem::*;
use windows::Win32::UI::Shell::*;
use windows::Win32::UI::WindowsAndMessaging::*;

use crate::render::{engine_beside, render, Image};

const CLSID_THUMBNAIL: GUID = GUID::from_u128(0x59e75eb2_4005_4256_b8c2_7cdff0949076);
const CLSID_PREVIEW: GUID = GUID::from_u128(0x0fbdc23e_5db5_436c_a691_78808d2b8aa7);
/// Explorer's handler slots and the 64-bit preview host (prevhost.exe).
const SHELLEX_THUMBNAIL: &str = "{e357fccd-a995-4576-b01f-234630154e96}";
const SHELLEX_PREVIEW: &str = "{8895b1c6-b41f-4c1c-a562-0d564250836f}";
const PREVHOST_APPID: &str = "{6d2b5079-2f0b-48dd-ab7f-97cec514d30b}";

static MODULE: AtomicUsize = AtomicUsize::new(0);

fn module() -> HMODULE {
    HMODULE(MODULE.load(Ordering::Relaxed) as *mut c_void)
}

fn dll_path() -> PathBuf {
    let mut buf = [0u16; 1024];
    let len = unsafe { GetModuleFileNameW(module(), &mut buf) } as usize;
    PathBuf::from(String::from_utf16_lossy(&buf[..len]))
}

fn engine() -> PathBuf {
    engine_beside(&dll_path())
}

#[no_mangle]
extern "system" fn DllMain(instance: HINSTANCE, reason: u32, _: *mut c_void) -> BOOL {
    if reason == 1 {
        // DLL_PROCESS_ATTACH
        MODULE.store(instance.0 as usize, Ordering::Relaxed);
    }
    TRUE
}

// ---- What the handler was given -------------------------------------------

#[derive(Default)]
enum Source {
    #[default]
    None,
    File(PathBuf),
    /// A stream copied to a temp file: no vault around it.
    Temp(PathBuf),
}

impl Source {
    fn path(&self) -> Option<&Path> {
        match self {
            Source::None => None,
            Source::File(p) | Source::Temp(p) => Some(p),
        }
    }
}

impl Drop for Source {
    fn drop(&mut self) {
        if let Source::Temp(path) = self {
            let _ = std::fs::remove_file(path);
        }
    }
}

fn from_file(path: &PCWSTR) -> Result<Source> {
    let text = unsafe { path.to_string() }.map_err(|_| Error::from(E_INVALIDARG))?;
    Ok(Source::File(PathBuf::from(text)))
}

fn from_item(item: Option<&IShellItem>) -> Result<Source> {
    let item = item.ok_or_else(|| Error::from(E_INVALIDARG))?;
    unsafe {
        let name = item.GetDisplayName(SIGDN_FILESYSPATH)?;
        let text = name.to_string();
        CoTaskMemFree(Some(name.0 as *const c_void));
        Ok(Source::File(PathBuf::from(text.map_err(|_| Error::from(E_INVALIDARG))?)))
    }
}

fn from_stream(stream: Option<&IStream>) -> Result<Source> {
    let stream = stream.ok_or_else(|| Error::from(E_INVALIDARG))?;
    let mut bytes = Vec::new();
    let mut chunk = vec![0u8; 64 * 1024];
    loop {
        let mut read = 0u32;
        unsafe {
            stream
                .Read(chunk.as_mut_ptr() as *mut c_void, chunk.len() as u32, Some(&mut read))
                .ok()?;
        }
        if read == 0 {
            break;
        }
        bytes.extend_from_slice(&chunk[..read as usize]);
        if bytes.len() > 16 << 20 {
            return Err(E_FAIL.into());
        }
    }
    let dir = std::env::temp_dir().join(format!("anthorum-shell-{}", std::process::id()));
    std::fs::create_dir_all(&dir).map_err(|_| Error::from(E_FAIL))?;
    let nanos = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    let path = dir.join(format!("{nanos}.typ"));
    std::fs::write(&path, bytes).map_err(|_| Error::from(E_FAIL))?;
    Ok(Source::Temp(path))
}

fn render_source(source: &Source, size: u32) -> std::result::Result<Image, String> {
    let path = source.path().ok_or("no file")?;
    let root = match source {
        Source::Temp(p) => p.parent(),
        _ => None,
    };
    render(&engine(), path, root, size, Duration::from_secs(20))
}

fn bitmap(image: &Image) -> Result<HBITMAP> {
    let info = BITMAPINFO {
        bmiHeader: BITMAPINFOHEADER {
            biSize: std::mem::size_of::<BITMAPINFOHEADER>() as u32,
            biWidth: image.width as i32,
            biHeight: -(image.height as i32),
            biPlanes: 1,
            biBitCount: 32,
            biCompression: BI_RGB.0,
            ..Default::default()
        },
        ..Default::default()
    };
    let mut bits: *mut c_void = std::ptr::null_mut();
    unsafe {
        let bitmap = CreateDIBSection(None, &info, DIB_RGB_COLORS, &mut bits, None, 0)?;
        if bits.is_null() {
            let _ = DeleteObject(bitmap);
            return Err(E_OUTOFMEMORY.into());
        }
        std::ptr::copy_nonoverlapping(image.bgra.as_ptr(), bits as *mut u8, image.bgra.len());
        Ok(bitmap)
    }
}

// ---- Thumbnail --------------------------------------------------------------

#[implement(IThumbnailProvider, IInitializeWithItem, IInitializeWithFile, IInitializeWithStream)]
#[derive(Default)]
struct Thumbnail {
    source: RefCell<Source>,
}

impl IInitializeWithFile_Impl for Thumbnail_Impl {
    fn Initialize(&self, path: &PCWSTR, _mode: u32) -> Result<()> {
        *self.source.borrow_mut() = from_file(path)?;
        Ok(())
    }
}

impl IInitializeWithItem_Impl for Thumbnail_Impl {
    fn Initialize(&self, item: Option<&IShellItem>, _mode: u32) -> Result<()> {
        *self.source.borrow_mut() = from_item(item)?;
        Ok(())
    }
}

impl IInitializeWithStream_Impl for Thumbnail_Impl {
    fn Initialize(&self, stream: Option<&IStream>, _mode: u32) -> Result<()> {
        *self.source.borrow_mut() = from_stream(stream)?;
        Ok(())
    }
}

impl IThumbnailProvider_Impl for Thumbnail_Impl {
    fn GetThumbnail(&self, cx: u32, bmp: *mut HBITMAP, alpha: *mut WTS_ALPHATYPE) -> Result<()> {
        let image = render_source(&self.source.borrow(), cx.clamp(16, 2048)).map_err(|_| Error::from(E_FAIL))?;
        unsafe {
            *bmp = bitmap(&image)?;
            *alpha = WTSAT_RGB;
        }
        Ok(())
    }
}

// ---- Preview pane -----------------------------------------------------------

/// Long side of the rendered page; the pane scales it to fit.
const PREVIEW_PIXELS: u32 = 1800;

struct Pane {
    bitmap: Option<(HBITMAP, i32, i32)>,
    message: Vec<u16>,
}

#[implement(IPreviewHandler, IInitializeWithItem, IInitializeWithFile, IInitializeWithStream, IObjectWithSite, IOleWindow)]
#[derive(Default)]
struct Preview {
    source: RefCell<Source>,
    parent: Cell<HWND>,
    rect: Cell<RECT>,
    window: Cell<HWND>,
    site: RefCell<Option<IUnknown>>,
}

impl Preview_Impl {
    fn place(&self) {
        let window = self.window.get();
        if window.0.is_null() {
            return;
        }
        let r = self.rect.get();
        unsafe {
            let _ = SetWindowPos(window, None, r.left, r.top, r.right - r.left, r.bottom - r.top, SWP_NOZORDER | SWP_NOACTIVATE);
            let _ = InvalidateRect(window, None, TRUE);
        }
    }
}

impl IInitializeWithFile_Impl for Preview_Impl {
    fn Initialize(&self, path: &PCWSTR, _mode: u32) -> Result<()> {
        *self.source.borrow_mut() = from_file(path)?;
        Ok(())
    }
}

impl IInitializeWithItem_Impl for Preview_Impl {
    fn Initialize(&self, item: Option<&IShellItem>, _mode: u32) -> Result<()> {
        *self.source.borrow_mut() = from_item(item)?;
        Ok(())
    }
}

impl IInitializeWithStream_Impl for Preview_Impl {
    fn Initialize(&self, stream: Option<&IStream>, _mode: u32) -> Result<()> {
        *self.source.borrow_mut() = from_stream(stream)?;
        Ok(())
    }
}

impl IPreviewHandler_Impl for Preview_Impl {
    fn SetWindow(&self, hwnd: HWND, rect: *const RECT) -> Result<()> {
        self.parent.set(hwnd);
        if !rect.is_null() {
            self.rect.set(unsafe { *rect });
        }
        let window = self.window.get();
        if !window.0.is_null() {
            unsafe {
                let _ = SetParent(window, hwnd);
            }
        }
        self.place();
        Ok(())
    }

    fn SetRect(&self, rect: *const RECT) -> Result<()> {
        if !rect.is_null() {
            self.rect.set(unsafe { *rect });
        }
        self.place();
        Ok(())
    }

    fn DoPreview(&self) -> Result<()> {
        if !self.window.get().0.is_null() {
            return Ok(());
        }
        let pane = match render_source(&self.source.borrow(), PREVIEW_PIXELS) {
            Ok(image) => Pane {
                bitmap: Some((bitmap(&image)?, image.width as i32, image.height as i32)),
                message: Vec::new(),
            },
            Err(error) => Pane {
                bitmap: None,
                message: format!("Anthorum can't show this note.\n\n{error}").encode_utf16().collect(),
            },
        };
        register_class();
        let r = self.rect.get();
        let state = Box::into_raw(Box::new(pane));
        let window = unsafe {
            CreateWindowExW(
                WINDOW_EX_STYLE(0),
                CLASS_NAME,
                PCWSTR::null(),
                WS_CHILD | WS_VISIBLE,
                r.left,
                r.top,
                r.right - r.left,
                r.bottom - r.top,
                self.parent.get(),
                None,
                HINSTANCE(module().0),
                Some(state as *const c_void),
            )
        };
        match window {
            Ok(window) => {
                self.window.set(window);
                Ok(())
            }
            Err(error) => {
                drop(unsafe { Box::from_raw(state) });
                Err(error)
            }
        }
    }

    fn Unload(&self) -> Result<()> {
        let window = self.window.replace(HWND::default());
        if !window.0.is_null() {
            unsafe {
                let _ = DestroyWindow(window);
            }
        }
        *self.source.borrow_mut() = Source::None;
        Ok(())
    }

    fn SetFocus(&self) -> Result<()> {
        Ok(())
    }

    fn QueryFocus(&self) -> Result<HWND> {
        Ok(unsafe { windows::Win32::UI::Input::KeyboardAndMouse::GetFocus() })
    }

    fn TranslateAccelerator(&self, _msg: *const MSG) -> Result<()> {
        Err(S_FALSE.into())
    }
}

impl IObjectWithSite_Impl for Preview_Impl {
    fn SetSite(&self, site: Option<&IUnknown>) -> Result<()> {
        *self.site.borrow_mut() = site.cloned();
        Ok(())
    }

    fn GetSite(&self, riid: *const GUID, out: *mut *mut c_void) -> Result<()> {
        match self.site.borrow().as_ref() {
            Some(site) => unsafe { site.query(riid, out).ok() },
            None => Err(E_FAIL.into()),
        }
    }
}

impl IOleWindow_Impl for Preview_Impl {
    fn GetWindow(&self) -> Result<HWND> {
        Ok(self.parent.get())
    }

    fn ContextSensitiveHelp(&self, _enter: BOOL) -> Result<()> {
        Err(E_NOTIMPL.into())
    }
}

const CLASS_NAME: PCWSTR = w!("AnthorumNotePreview");

fn register_class() {
    static ONCE: std::sync::Once = std::sync::Once::new();
    ONCE.call_once(|| unsafe {
        let class = WNDCLASSW {
            lpfnWndProc: Some(pane_proc),
            hInstance: HINSTANCE(module().0),
            lpszClassName: CLASS_NAME,
            hCursor: LoadCursorW(None, IDC_ARROW).unwrap_or_default(),
            ..Default::default()
        };
        RegisterClassW(&class);
    });
}

unsafe extern "system" fn pane_proc(hwnd: HWND, msg: u32, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
    match msg {
        WM_NCCREATE => {
            let create = &*(lparam.0 as *const CREATESTRUCTW);
            SetWindowLongPtrW(hwnd, GWLP_USERDATA, create.lpCreateParams as isize);
        }
        WM_SIZE => {
            let _ = InvalidateRect(hwnd, None, TRUE);
            return LRESULT(0);
        }
        WM_ERASEBKGND => return LRESULT(1),
        WM_PAINT => {
            let pane = GetWindowLongPtrW(hwnd, GWLP_USERDATA) as *const Pane;
            let mut ps = PAINTSTRUCT::default();
            let hdc = BeginPaint(hwnd, &mut ps);
            let mut client = RECT::default();
            let _ = GetClientRect(hwnd, &mut client);
            let background = CreateSolidBrush(COLORREF(0x00F3F3F3));
            FillRect(hdc, &client, background);
            let _ = DeleteObject(background);
            if let Some(pane) = pane.as_ref() {
                paint(hdc, client, pane);
            }
            let _ = EndPaint(hwnd, &ps);
            return LRESULT(0);
        }
        WM_DESTROY => {
            let pane = SetWindowLongPtrW(hwnd, GWLP_USERDATA, 0) as *mut Pane;
            if !pane.is_null() {
                let pane = Box::from_raw(pane);
                if let Some((bitmap, _, _)) = pane.bitmap {
                    let _ = DeleteObject(bitmap);
                }
            }
        }
        _ => {}
    }
    DefWindowProcW(hwnd, msg, wparam, lparam)
}

unsafe fn paint(hdc: HDC, client: RECT, pane: &Pane) {
    const MARGIN: i32 = 12;
    let (cw, ch) = (client.right - client.left - 2 * MARGIN, client.bottom - client.top - 2 * MARGIN);
    if cw <= 0 || ch <= 0 {
        return;
    }
    match pane.bitmap {
        Some((bitmap, bw, bh)) => {
            // Fit the page into the pane, centred.
            let scale = (cw as f64 / bw as f64).min(ch as f64 / bh as f64);
            let (w, h) = ((bw as f64 * scale) as i32, (bh as f64 * scale) as i32);
            let (x, y) = (client.left + MARGIN + (cw - w) / 2, client.top + MARGIN + (ch - h) / 2);
            let memory = CreateCompatibleDC(hdc);
            let old = SelectObject(memory, bitmap);
            SetStretchBltMode(hdc, HALFTONE);
            let _ = SetBrushOrgEx(hdc, 0, 0, None);
            let _ = StretchBlt(hdc, x, y, w, h, memory, 0, 0, bw, bh, SRCCOPY);
            SelectObject(memory, old);
            let _ = DeleteDC(memory);
        }
        None => {
            let mut text = pane.message.clone();
            let mut area = RECT {
                left: client.left + MARGIN,
                top: client.top + MARGIN,
                right: client.right - MARGIN,
                bottom: client.bottom - MARGIN,
            };
            SetBkMode(hdc, TRANSPARENT);
            DrawTextW(hdc, &mut text, &mut area, DT_LEFT | DT_TOP | DT_WORDBREAK);
        }
    }
}

// ---- Class factory and exports --------------------------------------------

#[implement(IClassFactory)]
struct Factory {
    clsid: GUID,
}

impl IClassFactory_Impl for Factory_Impl {
    fn CreateInstance(&self, outer: Option<&IUnknown>, riid: *const GUID, out: *mut *mut c_void) -> Result<()> {
        if out.is_null() {
            return Err(E_POINTER.into());
        }
        unsafe { *out = std::ptr::null_mut() };
        if outer.is_some() {
            return Err(CLASS_E_NOAGGREGATION.into());
        }
        let object: IUnknown = if self.clsid == CLSID_THUMBNAIL {
            Thumbnail::default().into()
        } else {
            Preview::default().into()
        };
        unsafe { object.query(riid, out).ok() }
    }

    fn LockServer(&self, _lock: BOOL) -> Result<()> {
        Ok(())
    }
}

#[no_mangle]
unsafe extern "system" fn DllGetClassObject(clsid: *const GUID, riid: *const GUID, out: *mut *mut c_void) -> HRESULT {
    if out.is_null() || clsid.is_null() {
        return E_POINTER;
    }
    *out = std::ptr::null_mut();
    let clsid = *clsid;
    if clsid != CLSID_THUMBNAIL && clsid != CLSID_PREVIEW {
        return CLASS_E_CLASSNOTAVAILABLE;
    }
    let factory: IClassFactory = Factory { clsid }.into();
    factory.query(riid, out)
}

#[no_mangle]
extern "system" fn DllCanUnloadNow() -> HRESULT {
    S_FALSE
}

// ---- Registration (per user) ----------------------------------------------

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain(Some(0)).collect()
}

fn set(key: &str, name: Option<&str>, value: &str) -> Result<()> {
    unsafe {
        let mut handle = HKEY::default();
        RegCreateKeyExW(
            HKEY_CURRENT_USER,
            PCWSTR(wide(key).as_ptr()),
            0,
            PCWSTR::null(),
            REG_OPTION_NON_VOLATILE,
            KEY_WRITE,
            None,
            &mut handle,
            None,
        )
        .ok()?;
        let data = wide(value);
        let bytes = std::slice::from_raw_parts(data.as_ptr() as *const u8, data.len() * 2);
        let name = name.map(wide);
        let result = RegSetValueExW(
            handle,
            name.as_ref().map_or(PCWSTR::null(), |n| PCWSTR(n.as_ptr())),
            0,
            REG_SZ,
            Some(bytes),
        );
        let _ = RegCloseKey(handle);
        result.ok()
    }
}

fn clsid(guid: GUID) -> String {
    format!("{{{guid:?}}}").to_lowercase()
}

#[no_mangle]
extern "system" fn DllRegisterServer() -> HRESULT {
    let register = || -> Result<()> {
        let dll = dll_path().to_string_lossy().into_owned();
        let thumbnail = clsid(CLSID_THUMBNAIL);
        let preview = clsid(CLSID_PREVIEW);
        for (id, name) in [(&thumbnail, "Anthorum note thumbnail"), (&preview, "Anthorum note preview")] {
            let base = format!(r"Software\Classes\CLSID\{id}");
            set(&base, None, name)?;
            set(&format!(r"{base}\InprocServer32"), None, &dll)?;
            set(&format!(r"{base}\InprocServer32"), Some("ThreadingModel"), "Apartment")?;
        }
        let base = format!(r"Software\Classes\CLSID\{preview}");
        set(&base, Some("DisplayName"), "Anthorum note preview")?;
        set(&base, Some("AppID"), PREVHOST_APPID)?;
        set(&format!(r"Software\Classes\.typ\ShellEx\{SHELLEX_THUMBNAIL}"), None, &thumbnail)?;
        set(&format!(r"Software\Classes\.typ\ShellEx\{SHELLEX_PREVIEW}"), None, &preview)?;
        set(
            r"Software\Microsoft\Windows\CurrentVersion\PreviewHandlers",
            Some(&preview),
            "Anthorum note preview",
        )?;
        unsafe { SHChangeNotify(SHCNE_ASSOCCHANGED, SHCNF_IDLIST, None, None) };
        Ok(())
    };
    match register() {
        Ok(()) => S_OK,
        Err(error) => error.code(),
    }
}

#[no_mangle]
extern "system" fn DllUnregisterServer() -> HRESULT {
    let thumbnail = clsid(CLSID_THUMBNAIL);
    let preview = clsid(CLSID_PREVIEW);
    unsafe {
        for key in [
            format!(r"Software\Classes\CLSID\{thumbnail}"),
            format!(r"Software\Classes\CLSID\{preview}"),
            format!(r"Software\Classes\.typ\ShellEx\{SHELLEX_THUMBNAIL}"),
            format!(r"Software\Classes\.typ\ShellEx\{SHELLEX_PREVIEW}"),
        ] {
            let _ = RegDeleteTreeW(HKEY_CURRENT_USER, PCWSTR(wide(&key).as_ptr()));
        }
        let _ = RegDeleteKeyValueW(
            HKEY_CURRENT_USER,
            w!(r"Software\Microsoft\Windows\CurrentVersion\PreviewHandlers"),
            PCWSTR(wide(&preview).as_ptr()),
        );
        SHChangeNotify(SHCNE_ASSOCCHANGED, SHCNF_IDLIST, None, None);
    }
    S_OK
}
