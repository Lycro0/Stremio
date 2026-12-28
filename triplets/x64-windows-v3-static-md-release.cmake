set(VCPKG_TARGET_ARCHITECTURE x64)
set(VCPKG_CRT_LINKAGE dynamic)
set(VCPKG_LIBRARY_LINKAGE static)
set(VCPKG_BUILD_TYPE release)
# Use MSVC's default x64 ISA for native dependencies. The AVX2 build of
# v2.0.0 faulted comparing a 20-byte field 28 bytes into a heap object.
