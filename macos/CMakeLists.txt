cmake_minimum_required(VERSION 3.24)
project(alicehub-macos LANGUAGES C CXX)

include(ExternalProject)

execute_process(
  COMMAND xcrun --sdk macosx --show-sdk-path
  OUTPUT_VARIABLE sdk_path
  OUTPUT_STRIP_TRAILING_WHITESPACE
  COMMAND_ERROR_IS_FATAL ANY)

set(stage "${CMAKE_BINARY_DIR}/stage")
set(angle_dir "${CMAKE_CURRENT_LIST_DIR}/build/angle")
set(deploy_target "14.0")

set(common
  -DCMAKE_SYSTEM_NAME=Darwin
  -DCMAKE_SYSTEM_PROCESSOR=arm64
  -DCMAKE_OSX_SYSROOT=${sdk_path}
  -DCMAKE_OSX_ARCHITECTURES=arm64
  -DCMAKE_OSX_DEPLOYMENT_TARGET=${deploy_target}
  -DCMAKE_BUILD_TYPE=Release
  -DCMAKE_INSTALL_PREFIX=${stage}
  -DCMAKE_STAGING_PREFIX=${stage}
  -DCMAKE_PREFIX_PATH=${stage}
  -DCMAKE_FIND_ROOT_PATH=${stage}
  -DCMAKE_IGNORE_PREFIX_PATH=/opt/homebrew|/usr/local
  -DCMAKE_POLICY_VERSION_MINIMUM=3.5
  -DCMAKE_POSITION_INDEPENDENT_CODE=ON
  -DBUILD_SHARED_LIBS=OFF
  -DBUILD_TESTING=OFF)

function(dependency name url hash)
  ExternalProject_Add(${name} URL ${url} URL_HASH ${hash}
    LIST_SEPARATOR |
    CMAKE_ARGS ${common} ${ARGN})
endfunction()

dependency(libogg https://github.com/xiph/ogg/releases/download/v1.3.5/libogg-1.3.5.tar.xz SHA1=5a368421a636f7faa4c2f662857cb507dffd7c99)

dependency(libvorbis https://github.com/xiph/vorbis/releases/download/v1.3.7/libvorbis-1.3.7.tar.xz SHA1=0a2dd71a999656b8091506839e8007a61a8fda1f)
ExternalProject_Add_StepDependencies(libvorbis configure libogg)

dependency(libopus https://github.com/xiph/opus/releases/download/v1.5.2/opus-1.5.2.tar.gz SHA256=65c1d2f78b9f2fb20082c38cbe47c951ad5839345876e46941612ee87f9a7ce1
  -DCMAKE_INSTALL_LIBDIR=lib
  -DOPUS_BUILD_SHARED_LIBRARY=OFF
  -DOPUS_BUILD_PROGRAMS=OFF
  -DOPUS_DISABLE_INTRINSICS=ON
  -DOPUS_INSTALL_PKG_CONFIG_MODULE=ON
  -DOPUS_INSTALL_CMAKE_CONFIG_MODULE=ON)

dependency(libjpeg-turbo https://github.com/libjpeg-turbo/libjpeg-turbo/releases/download/3.1.0/libjpeg-turbo-3.1.0.tar.gz SHA1=ba3c0152f14a504018de19c9f62250d8f3351525
  -DENABLE_SHARED=OFF -DENABLE_STATIC=ON -DWITH_TOOLS=OFF -DWITH_TESTS=OFF)

dependency(libwebp https://storage.googleapis.com/downloads.webmproject.org/releases/webp/libwebp-1.3.2.tar.gz SHA1=f941661a869df7347d7ca9208acb4e6d41f614de
  -DWEBP_BUILD_ANIM_UTILS=OFF -DWEBP_BUILD_CWEBP=OFF -DWEBP_BUILD_DWEBP=OFF
  -DWEBP_BUILD_GIF2WEBP=OFF -DWEBP_BUILD_IMG2WEBP=OFF -DWEBP_BUILD_VWEBP=OFF
  -DWEBP_BUILD_WEBPINFO=OFF -DWEBP_BUILD_WEBPMUX=OFF -DWEBP_BUILD_EXTRAS=OFF)

dependency(libpng https://download.sourceforge.net/libpng/libpng-1.6.47.tar.xz SHA256=b213cb381fbb1175327bd708a77aab708a05adde7b471bc267bd15ac99893631
  -DPNG_SHARED=OFF -DPNG_FRAMEWORK=OFF -DPNG_TESTS=OFF -DPNG_TOOLS=OFF -DPNG_ARM_NEON=on)

set(ffi_cc "${CMAKE_C_COMPILER} -target arm64-apple-macos${deploy_target} -isysroot ${sdk_path}")
ExternalProject_Add(libffi
  URL https://github.com/libffi/libffi/releases/download/v3.4.6/libffi-3.4.6.tar.gz
  URL_HASH SHA1=19251dfee520dff42acefe36bfe76d7168071e01
  PATCH_COMMAND ${CMAKE_COMMAND} -DSOURCE_DIR=<SOURCE_DIR>
    -P ${CMAKE_CURRENT_LIST_DIR}/../ios/patch-libffi.cmake
  CONFIGURE_COMMAND <SOURCE_DIR>/configure --host=aarch64-apple-darwin
    --prefix=${stage} --with-pic --disable-shared --disable-exec-static-tramp
    --disable-dependency-tracking --disable-builddir
    --disable-multi-os-directory --disable-structs --disable-raw-api --disable-docs
    "CC=${ffi_cc}" "AS=${ffi_cc}" AR=${CMAKE_AR} RANLIB=${CMAKE_RANLIB}
    gcc_cv_as_cfi_pseudo_op=no
  BUILD_COMMAND make -j8
  INSTALL_COMMAND make install)

ExternalProject_Add(libsndfile
  URL https://codeload.github.com/kichikuou/libsndfile/tar.gz/be82f4be73c77f1e759bda9dfe1625204441465a
  URL_HASH SHA256=926d146673bb6a9a9c1b600289e911e0f08cdc90bb9c6e54aef3a33c9e9bccb5
  LIST_SEPARATOR |
  CMAKE_ARGS ${common} -DENABLE_EXTERNAL_LIBS=ON -DENABLE_MPEG=OFF
    -DBUILD_PROGRAMS=OFF -DBUILD_EXAMPLES=OFF -DENABLE_CPACK=OFF)
ExternalProject_Add_Step(libsndfile alicehub_opus_patch
  COMMAND ${CMAKE_COMMAND} -DSOURCE_DIR=<SOURCE_DIR>
    -P ${CMAKE_CURRENT_LIST_DIR}/../cmake/patch-libsndfile-opus.cmake
  DEPENDEES patch DEPENDERS configure
  DEPENDS ${CMAKE_CURRENT_LIST_DIR}/../cmake/patch-libsndfile-opus.cmake)
ExternalProject_Add_StepDependencies(libsndfile configure libvorbis libopus)

dependency(libdeflate https://github.com/ebiggers/libdeflate/releases/download/v1.25/libdeflate-1.25.tar.gz SHA1=7e70557d094b54c3ee16f6c012976dc8d685b22a
  -DLIBDEFLATE_BUILD_SHARED_LIB=OFF -DLIBDEFLATE_GZIP_SUPPORT=OFF -DLIBDEFLATE_BUILD_GZIP=OFF)

dependency(SDL2 https://github.com/libsdl-org/SDL/releases/download/release-2.30.9/SDL2-2.30.9.tar.gz SHA1=9403df0573d47f62f2de074b582b87576bb4abbc
  -DSDL_SHARED=OFF -DSDL_STATIC=ON -DSDL_TEST=OFF -DSDL_TESTS=OFF
  -DSDL_COCOA=ON -DSDL_METAL=ON -DSDL_OPENGLES=ON -DSDL_X11=OFF)

ExternalProject_Add(freetype
  GIT_REPOSITORY https://github.com/freetype/freetype.git GIT_TAG VER-2-15-0 GIT_SHALLOW TRUE
  UPDATE_DISCONNECTED ON
  LIST_SEPARATOR |
  CMAKE_ARGS ${common} -DFT_DISABLE_HARFBUZZ=ON -DFT_DISABLE_BROTLI=ON
    -DFT_DISABLE_BZIP2=ON -DFT_DISABLE_PNG=ON)

ExternalProject_Add(xsystem4
  SOURCE_DIR ${CMAKE_CURRENT_LIST_DIR}/../xsystem4
  LIST_SEPARATOR |
  CMAKE_ARGS ${common}
    -DALICEHUB_MACOS=ON
    -DALICEHUB_ANGLE_INCLUDE_DIR=${angle_dir}/include
    -DALICEHUB_ANGLE_LIB_DIR=${angle_dir}/lib
    -DCMAKE_C_FLAGS=-fno-common
    -DCMAKE_MODULE_PATH=${CMAKE_CURRENT_LIST_DIR}/../cmake
  BUILD_ALWAYS YES)
ExternalProject_Add_StepDependencies(xsystem4 configure
  SDL2 freetype libjpeg-turbo libwebp libpng libffi libsndfile libdeflate)
