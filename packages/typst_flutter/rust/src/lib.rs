#![allow(unexpected_cfgs)]
// Opened for this crate in .cargo/config.toml.
#![feature(alloc_error_hook)]

pub mod api;
#[cfg(any(
    all(target_os = "android", target_arch = "aarch64"),
    all(target_os = "macos", target_arch = "aarch64")
))]
mod lean_tokenizer;
mod limits;
#[cfg(any(target_os = "macos", test))]
pub mod quicklook_ffi;

#[allow(clippy::all, clippy::not_unsafe_ptr_arg_deref)]
pub mod frb_generated;

#[cfg(feature = "p2p")]
mod p2p_node;
#[cfg(not(feature = "p2p"))]
mod p2p_stub;

#[cfg(all(target_os = "android", feature = "p2p"))]
#[unsafe(no_mangle)]
pub extern "system" fn Java_org_anthorum_app_MainActivity_initP2p(
    env: jni::JNIEnv<'_>,
    _activity: jni::objects::JObject<'_>,
    context: jni::objects::JObject<'_>,
) -> jni::sys::jboolean {
    static INITIALIZED: std::sync::OnceLock<bool> = std::sync::OnceLock::new();
    *INITIALIZED.get_or_init(|| {
        let Ok(vm) = env.get_java_vm() else {
            return false;
        };
        let Ok(global) = env.new_global_ref(context) else {
            return false;
        };
        let context = global.as_obj().as_raw().cast();
        std::mem::forget(global);
        unsafe { iroh::dns::install_android_jni_context(vm.get_java_vm_pointer().cast(), context) };
        true
    }) as jni::sys::jboolean
}

/// `BluetoothNode.bridge`: joins `peer` over the Bluetooth link behind `port`
/// on 127.0.0.1, or ends that with 0. This node's own UDP port, 0 when it
/// does not run or `peer` is not paired.
#[cfg(all(target_os = "android", feature = "p2p"))]
#[unsafe(no_mangle)]
pub extern "system" fn Java_org_anthorum_app_BluetoothNode_bridge(
    mut env: jni::JNIEnv<'_>,
    _object: jni::objects::JObject<'_>,
    peer: jni::objects::JString<'_>,
    port: jni::sys::jint,
) -> jni::sys::jint {
    let Ok(peer) = env.get_string(&peer) else {
        return 0;
    };
    let port = u16::try_from(port).ok().filter(|port| *port != 0);
    let own = std::panic::catch_unwind(|| p2p_node::set_bridge(&String::from(peer), port));
    own.ok().flatten().unwrap_or(0).into()
}

/// `BluetoothNode.route`: how `peer` is connected now, without calling it.
#[cfg(all(target_os = "android", feature = "p2p"))]
#[unsafe(no_mangle)]
pub extern "system" fn Java_org_anthorum_app_BluetoothNode_route(
    mut env: jni::JNIEnv<'_>,
    _object: jni::objects::JObject<'_>,
    peer: jni::objects::JString<'_>,
) -> jni::sys::jstring {
    let route = match env.get_string(&peer) {
        Ok(peer) => p2p_node::live_route(&String::from(peer)),
        Err(_) => "offline",
    };
    env.new_string(route)
        .map_or(std::ptr::null_mut(), |route| route.into_raw())
}

/// `MainActivity.networkChanged`: Android tells an app, and no native code,
/// that its network is another one. Unheard, the node goes on with sockets and
/// addresses of the old one and no paired device reaches it.
#[cfg(all(target_os = "android", feature = "p2p"))]
#[unsafe(no_mangle)]
pub extern "system" fn Java_org_anthorum_app_MainActivity_networkChanged(
    _env: jni::JNIEnv<'_>,
    _activity: jni::objects::JObject<'_>,
) {
    let _ = std::panic::catch_unwind(p2p_node::network_changed);
}
