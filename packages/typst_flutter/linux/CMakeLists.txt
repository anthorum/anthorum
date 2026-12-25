cmake_minimum_required(VERSION 3.14)
project(typst_flutter LANGUAGES CXX)

# ── Pre-built binary detection ─────────────────────────────────────────────────
#
# The pre-built .so is placed by tool/setup_typst_native.sh at:
#   <package_root>/.typst_flutter_prebuilt/linux/libtypst_flutter.so
#
# CMAKE_CURRENT_SOURCE_DIR is the plugin's linux/ directory (may be inside the
# pub cache). The consumer app root is two levels up from there:
#   <pub_cache>/typst_flutter-x.y.z/linux/ → ../../ → consumer app root
# (or for a local path dep: <repo>/linux/ → ../../ → consumer app root)

set(_prebuilt_so
  "${CMAKE_CURRENT_SOURCE_DIR}/../.typst_flutter_prebuilt/linux/libtypst_flutter.so"
)

if(NOT EXISTS "${_prebuilt_so}")
  message(FATAL_ERROR
    "typst_flutter: libtypst_flutter.so not found at:\n"
    "  ${_prebuilt_so}\n\n"
    "Run once from your app root:\n"
    "  ./tool/setup_typst_native.sh\n"
  )
endif()

# Tell Flutter to bundle the pre-built .so into the Linux application
set(typst_flutter_bundled_libraries
  "${_prebuilt_so}"
  PARENT_SCOPE
)
