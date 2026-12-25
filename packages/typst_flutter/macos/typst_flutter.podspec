#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html.
# Run `pod lib lint typst_flutter.podspec` to validate before publishing.
#
Pod::Spec.new do |s|
  s.name             = 'typst_flutter'
  s.version          = '1.0.0'
  s.summary          = 'Typst compiler natively in Flutter via Rust FFI.'
  s.description      = <<-DESC
    Embeds the Typst typesetting compiler natively in Flutter apps via Rust
    FFI. Compile Typst markup to PDF or rendered images on macOS with no WASM,
    no WebView, and no server required.
    Run tool/setup_typst_native.sh of the Anthorum repository first.
  DESC
  s.homepage         = 'https://github.com/ajmalbuv/typst_flutter'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'Ajmal' => 'ajmalbuv@gmail.com' }

  s.source           = { :path => '.' }
  s.source_files     = 'Classes/**/*'
  s.dependency 'FlutterMacOS'
  s.frameworks = 'SystemConfiguration'

  s.platform = :osx, '10.15'
  s.swift_version = '5.0'

  # ── Pre-built binary detection ──────────────────────────────────────────────
  #
  # When tool/setup_typst_native.sh has been run, the static lib is at:
  #   {package_root}/.typst_flutter_prebuilt/macos/libtypst_flutter.a
  # __dir__ is the directory containing this podspec (the macos/ directory).

  prebuilt_lib = File.join(
    __dir__, '../.typst_flutter_prebuilt/macos/libtypst_flutter.a'
  )

  if File.exist?(prebuilt_lib)
    # ── Pre-built path ──────────────────────────────────────────────────────
    # Link the archive normally and keep only the entry points Dart (FFI) and
    # the Quick Look extension look up. -force_load pulled every member, and
    # the statically linked ONNX Runtime ships duplicate protobuf objects.
    keep = `nm -gjU "#{prebuilt_lib}" 2>/dev/null`.lines.map(&:strip)
      .grep(/\A_(frb|store_dart|typst_ql)/).uniq
      .map { |sym| "-Wl,-u,#{sym}" }.join(' ')
    s.pod_target_xcconfig = {
      'DEFINES_MODULE' => 'YES',
      # -lc++: the arm64 slice statically links ONNX Runtime (C++).
      'OTHER_LDFLAGS'  => "\"#{prebuilt_lib}\" #{keep} -lc++",
    }
  else
    # ── No Cargokit fallback on macOS CMake path ────────────────────────────
    # Emit a clear build error rather than a silent link failure.
    raise <<~MSG

      ╔══════════════════════════════════════════════════════════════════╗
      ║  typst_flutter: libtypst_flutter.a not found!                   ║
      ║                                                                  ║
      ║  Run once from your app root, then re-run `pod install`:        ║
      ║    ./tool/setup_typst_native.sh                                  ║
      ╚══════════════════════════════════════════════════════════════════╝
    MSG
  end
end
