# CMakeLists.txt for Android build

cmake_minimum_required(VERSION 3.14)
project(xsystem4 LANGUAGES C)
set(CMAKE_C_STANDARD 11)

# Apply to the engine and its fetched SDL/cglm shared libraries. Some NDK
# toolchain modes ignore ANDROID_SUPPORT_FLEXIBLE_PAGE_SIZES.
if(ANDROID)
  add_link_options("LINKER:-z,max-page-size=16384")
endif()

if(NINTENDO_SWITCH)
  add_compile_options(-ffunction-sections -fdata-sections)
endif()

include(FetchContent)
if(ALICEHUB_LINUX)
  include(CheckCSourceCompiles)
  find_package(PkgConfig REQUIRED)
  pkg_check_modules(CGLM IMPORTED_TARGET cglm)
  if(CGLM_FOUND)
    set(XSYS4_CGLM_TARGET PkgConfig::CGLM)
  else()
    set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
    set(CGLM_SHARED OFF CACHE BOOL "" FORCE)
    set(CGLM_STATIC ON CACHE BOOL "" FORCE)
    FetchContent_Declare(
      cglm
      URL https://github.com/recp/cglm/archive/refs/tags/v0.9.2.tar.gz
      URL_HASH SHA1=cb8472aa8c2ab67b66378dbaf10c2c7368d4e4c3
    )
    FetchContent_MakeAvailable(cglm)
    set(XSYS4_CGLM_TARGET cglm)
  endif()

  pkg_check_modules(FFI REQUIRED IMPORTED_TARGET libffi)
  set(XSYS4_FFI_TARGET PkgConfig::FFI)

  find_package(Freetype REQUIRED)
  find_package(SDL2 QUIET)
  if(TARGET SDL2::SDL2)
    set(XSYS4_SDL2_TARGET SDL2::SDL2)
  else()
    pkg_check_modules(LINUX_SDL2 REQUIRED IMPORTED_TARGET sdl2)
    set(XSYS4_SDL2_TARGET PkgConfig::LINUX_SDL2)
  endif()

  pkg_check_modules(SNDFILE REQUIRED IMPORTED_TARGET sndfile)
  set(XSYS4_SNDFILE_TARGET PkgConfig::SNDFILE)
  set(CMAKE_REQUIRED_INCLUDES ${SNDFILE_INCLUDE_DIRS})
  set(CMAKE_REQUIRED_LIBRARIES ${SNDFILE_LINK_LIBRARIES})
  check_c_source_compiles("
    #include <sndfile.h>
    int main(void) { return SF_FORMAT_OPUS == 0; }
  " LINUX_SNDFILE_HAS_OPUS)
  unset(CMAKE_REQUIRED_INCLUDES)
  unset(CMAKE_REQUIRED_LIBRARIES)
  if(NOT LINUX_SNDFILE_HAS_OPUS)
    message(WARNING "libsndfile headers do not declare SF_FORMAT_OPUS; Opus audio may be unavailable")
  endif()

  pkg_check_modules(LINUX_GLES REQUIRED IMPORTED_TARGET glesv2)
  find_package(PNG REQUIRED)
  find_package(ZLIB REQUIRED)
  find_package(Threads REQUIRED)
else()
  if(ALICEHUB_IOS OR ALICEHUB_MACOS OR NINTENDO_SWITCH)
    set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
    set(CGLM_SHARED OFF CACHE BOOL "" FORCE)
    set(CGLM_STATIC ON CACHE BOOL "" FORCE)
  endif()

  if(ALICEHUB_MACOS AND EXISTS "${CMAKE_STAGING_PREFIX}/lib/libcglm.a" AND EXISTS "${CMAKE_STAGING_PREFIX}/include/cglm/cglm.h")
    add_library(cglm_prestage STATIC IMPORTED)
    set_target_properties(cglm_prestage PROPERTIES
      IMPORTED_LOCATION "${CMAKE_STAGING_PREFIX}/lib/libcglm.a"
      INTERFACE_INCLUDE_DIRECTORIES "${CMAKE_STAGING_PREFIX}/include")
    set(XSYS4_CGLM_TARGET cglm_prestage)
    set(XSYS4_CGLM_PRESTAGED TRUE)
  else()
    FetchContent_Declare(
      cglm
      URL https://github.com/recp/cglm/archive/refs/tags/v0.9.2.tar.gz
      URL_HASH SHA1=cb8472aa8c2ab67b66378dbaf10c2c7368d4e4c3
    )
    FetchContent_MakeAvailable(cglm)
    set(XSYS4_CGLM_TARGET cglm)
    set(XSYS4_CGLM_PRESTAGED FALSE)
  endif()

  add_library(ffi STATIC IMPORTED)
  set_target_properties(ffi PROPERTIES
    IMPORTED_LOCATION ${CMAKE_STAGING_PREFIX}/lib/libffi.a
    INTERFACE_INCLUDE_DIRECTORIES ${CMAKE_STAGING_PREFIX}/include)
  set(XSYS4_FFI_TARGET ffi)

  find_package(Freetype REQUIRED)
  find_package(SDL2 REQUIRED)
  set(XSYS4_SDL2_TARGET SDL2::SDL2)
  if(NINTENDO_SWITCH AND CMAKE_STAGING_PREFIX)
    list(PREPEND CMAKE_FIND_ROOT_PATH "${CMAKE_STAGING_PREFIX}")
  endif()
  find_package(SndFile REQUIRED)
  if(NOT SndFile_WITH_EXTERNAL_LIBS OR NOT SndFile_WITH_OPUS)
    message(FATAL_ERROR "libsndfile must be built with Ogg Vorbis and Ogg Opus support")
  endif()
  set(XSYS4_SNDFILE_TARGET SndFile::sndfile)
  find_package(ZLIB REQUIRED)
endif()

add_subdirectory(subprojects/libsys4)

if(ALICEHUB_IOS)
  enable_language(OBJC)
  add_library(xsystem4 STATIC)
  target_sources(xsystem4 PRIVATE ../ios/EnginePlatform.m)
  set_source_files_properties(../ios/EnginePlatform.m PROPERTIES COMPILE_OPTIONS -fobjc-arc)
  target_include_directories(xsystem4 PRIVATE ../ios)
  target_compile_definitions(xsystem4 PRIVATE ALICEHUB_IOS SDL_MAIN_HANDLED)
elseif(ALICEHUB_MACOS)
  enable_language(OBJC)
  add_library(xsystem4 STATIC)
  target_sources(xsystem4 PRIVATE ../macos/EnginePlatformMac.m)
  set_source_files_properties(../macos/EnginePlatformMac.m PROPERTIES COMPILE_OPTIONS -fobjc-arc)
  target_include_directories(xsystem4 PRIVATE ../macos "${ALICEHUB_ANGLE_INCLUDE_DIR}")
  target_compile_definitions(xsystem4 PRIVATE ALICEHUB_MACOS SDL_MAIN_HANDLED)
elseif(NINTENDO_SWITCH)
  add_executable(xsystem4)
  target_compile_definitions(xsystem4 PRIVATE
    ALICEHUB_SWITCH_XSYSTEM4
    ALICEHUB_RUNTIME_MENU
    ALICEHUB_CONTROLS
    SDL_MAIN_HANDLED
    XSYS4_DATA_DIR="romfs:")
  include(../cmake/switch/Packaging.cmake)
  set(romfs "${CMAKE_CURRENT_BINARY_DIR}/romfs")
  file(REMOVE_RECURSE "${romfs}/fonts")
  file(COPY shaders DESTINATION "${romfs}")
  alicehub_switch_package(xsystem4 "${romfs}")
  target_sources(xsystem4 PRIVATE ../cmake/switch/hub/runtime_menu_system4.c)
elseif(ALICEHUB_LINUX)
  add_executable(xsystem4)
  target_compile_definitions(xsystem4 PRIVATE
    ALICEHUB_LINUX
    ALICEHUB_RUNTIME_MENU
    ALICEHUB_CONTROLS
    ALICEHUB_ENGINE="xsystem4"
    XSYS4_DATA_DIR="share/alicehub/xsystem4")
  if(LINUX_SNDFILE_HAS_OPUS)
    target_compile_definitions(xsystem4 PRIVATE HAVE_OPUS=1)
  endif()
  target_include_directories(xsystem4 PRIVATE
    "${CMAKE_CURRENT_SOURCE_DIR}/../cmake/switch"
    "${CMAKE_CURRENT_SOURCE_DIR}/../cmake/switch/hub")
  target_sources(xsystem4 PRIVATE
    ../cmake/switch/hub/runtime_menu.c
    ../cmake/switch/hub/runtime_capture.c
    ../cmake/switch/hub/runtime_menu_system4.c
    ../cmake/switch/hub/controller_profile.c
    ../cmake/switch/hub/controller_runtime.c
    ../cmake/switch/hub/model.c
    ../cmake/switch/hub/platform_linux.c)
else()
  add_library(xsystem4 SHARED)
endif()

target_compile_definitions(xsystem4 PRIVATE
  _DEFAULT_SOURCE
  USE_GLES
  )

target_include_directories(xsystem4 PRIVATE include)

execute_process(
  COMMAND git rev-parse --short HEAD
  WORKING_DIRECTORY ${CMAKE_SOURCE_DIR}
  OUTPUT_VARIABLE VCS_TAG
  OUTPUT_STRIP_TRAILING_WHITESPACE)
configure_file(src/version.h.in version.h)
include_directories(${CMAKE_CURRENT_BINARY_DIR})

target_sources(xsystem4 PRIVATE
  src/audio.c
  src/audio_meta.c
  src/audio_mixer.c
  src/asset_manager.c
  src/base64.c
  src/cJSON.c
  src/draw.c
  src/effect.c
  src/ffi.c
  src/font_freetype.c
  src/font_fnl.c
  src/format.c
  src/hacks.c
  src/escalayer_reboot_cn_ui.c
  src/heap.c
  src/icon.c
  src/id_pool.c
  src/input.c
  src/json.c
  src/message_layout.c
  src/movie_plmpeg.c
  src/modifier.c
  src/msgqueue.c
  src/page.c
  src/resume.c
  src/savedata.c
  src/scene.c
  src/screenshot.c
  src/sprite.c
  src/swf.c
  src/system4.c
  src/text.c
  src/util.c
  src/video.c
  src/vm.c
  src/vm_v12.c

  src/3d/collision.c
  src/3d/debug.c
  src/3d/model.c
  src/3d/mpr.c
  src/3d/parser.c
  src/3d/particle.c
  src/3d/reign.c
  src/3d/renderer.c
  src/3d/s3de.c

  src/dungeon/dgn.c
  src/dungeon/dtx.c
  src/dungeon/dungeon.c
  src/dungeon/generator.c
  src/dungeon/map.c
  src/dungeon/mtrand43.c
  src/dungeon/polyobj.c
  src/dungeon/renderer.c
  src/dungeon/skybox.c
  src/dungeon/tes.c

  src/parts/activity.c
  src/parts/widgets.c
  src/parts/scrollbar.c
  src/parts/message_window.c
  src/parts/construction.c
  src/parts/debug.c
  src/parts/flash.c
  src/parts/flat.c
  src/parts/input.c
  src/parts/layoutbox.c
  src/parts/message.c
  src/parts/motion.c
  src/parts/parts.c
  src/parts/texture.c
  src/parts/render.c
  src/parts/text.c
  src/parts/save.c

  src/hll/ACXLoader.c
  src/hll/ADVSYS.c
  src/hll/AFAFactory.c
  src/hll/AliceLogo.c
  src/hll/AliceLogo2.c
  src/hll/AliceLogo3.c
  src/hll/AliceLogo4.c
  src/hll/AliceLogo5.c
  src/hll/AnteaterADVEngine.c
  src/hll/AnteaterADVLogList.c
  src/hll/Array.c
  src/hll/BanMisc.c
  src/hll/Bitarray.c
  src/hll/CalcTable.c
  src/hll/CGManager.c
  src/hll/CharSpriteManager.c
  src/hll/ChipmunkSpriteEngine.c
  src/hll/ChrLoader.c
  src/hll/CommonSystemData.c
  src/hll/Confirm.c
  src/hll/Confirm2.c
  src/hll/Confirm3.c
  src/hll/CrayfishLogViewer.c
  src/hll/Cursor.c
  src/hll/DALKDemo.c
  src/hll/DALKEDemo.c
  src/hll/Data.c
  src/hll/DataFile.c
  src/hll/Discord.c
  src/hll/DrawDungeon.c
  src/hll/DrawEffect.c
  src/hll/DrawGraph.c
  src/hll/DrawMovie.c
  src/hll/DrawNumeral.c
  src/hll/DrawPluginManager.c
  src/hll/DrawRain.c
  src/hll/DrawRipple.c
  src/hll/DrawSimpleText.c
  src/hll/DrawSnow.c
  src/hll/File.c
  src/hll/File2.c
  src/hll/FileOperation.c
  src/hll/FillAngle.c
  src/hll/GoatGUIEngine.c
  src/hll/Gpx2Plus.c
  src/hll/GUIEngine.c
  src/hll/HashMap.c
  src/hll/HTTPDownloader.c
  src/hll/iarray.c
  src/hll/IbisInputEngine.c
  src/hll/InputDevice.c
  src/hll/InputString.c
  src/hll/KiwiSoundEngine.c
  src/hll/KiwiSoundEngine_v12.c
  src/hll/LoadCG.c
  src/hll/MADLoader.c
  src/hll/MainEXFile.c
  src/hll/MainEXFile_v12.c
  src/hll/MainSurface.c
  src/hll/MamanyoDemo.c
  src/hll/MamanyoSDemo.c
  src/hll/MarmotModelEngine.c
  src/hll/Math.c
  src/hll/MapLoader.c
  src/hll/MenuMsg.c
  src/hll/MonsterInfo.c
  src/hll/MsgLogManager.c
  src/hll/MsgLogViewer.c
  src/hll/MsgSkip.c
  src/hll/MusicSystem.c
  src/hll/NewFont.c
  src/hll/OutputLog.c
  src/hll/P3MapSprite.c
  src/hll/P3SquareSprite.c
  src/hll/PassRegister.c
  src/hll/PastelChime2.c
  src/hll/PartsEngine.c
  src/hll/PixelRestore.c
  src/hll/PlayDemo.c
  src/hll/PlayMovie.c
  src/hll/ReignEngine.c
  src/hll/SACT2.c
  src/hll/SengokuRanceFont.c
  src/hll/SoundFilePlayer.c
  src/hll/Sound2ex.c
  src/hll/StoatSpriteEngine.c
  src/hll/StretchHelper.c
  src/hll/SystemService.c
  src/hll/Sys43VM.c
  src/hll/SystemServiceEx.c
  src/hll/TextSurfaceManager.c
  src/hll/Timer.c
  src/hll/Toushin3Loader.c
  src/hll/vmAnime.c
  src/hll/vmArray.c
  src/hll/vmCG.c
  src/hll/vmChrLoader.c
  src/hll/vmCursor.c
  src/hll/vmDalkGaiden.c
  src/hll/vmData.c
  src/hll/vmDialog.c
  src/hll/vmDrawGauge.c
  src/hll/vmDrawMsg.c
  src/hll/vmDrawNumber.c
  src/hll/vmFile.c
  src/hll/vmGraph.c
  src/hll/vmGraphQuake.c
  src/hll/vmKey.c
  src/hll/vmMapLoader.c
  src/hll/vmMsgLog.c
  src/hll/vmMusic.c
  src/hll/vmSound.c
  src/hll/vmSprite.c
  src/hll/vmString.c
  src/hll/vmSurface.c
  src/hll/vmSystem.c
  src/hll/vmTimer.c
  src/hll/ValueEncryption.c
  src/hll/VSFile.c
  )

target_link_libraries(xsystem4 PRIVATE
  m ZLIB::ZLIB ${XSYS4_SDL2_TARGET} Freetype::Freetype ${XSYS4_FFI_TARGET} ${XSYS4_CGLM_TARGET} ${XSYS4_SNDFILE_TARGET} sys4)
if(ALICEHUB_IOS)
  target_link_libraries(xsystem4 PRIVATE "-framework OpenGLES")
  install(TARGETS sys4 cglm)
  install(FILES include/xsystem4_main.h include/modifier_api.h DESTINATION include)
elseif(ALICEHUB_MACOS)
  target_link_directories(xsystem4 PRIVATE "${ALICEHUB_ANGLE_LIB_DIR}")
  target_link_libraries(xsystem4 PRIVATE GLESv2 EGL)
  if(XSYS4_CGLM_PRESTAGED)
    install(TARGETS sys4)
  else()
    install(TARGETS sys4 cglm)
  endif()
  install(FILES include/xsystem4_main.h include/modifier_api.h DESTINATION include)
elseif(NINTENDO_SWITCH)
  find_package(PkgConfig REQUIRED)
  pkg_check_modules(SWITCH_GLES REQUIRED IMPORTED_TARGET glesv2)
  target_link_libraries(xsystem4 PRIVATE PkgConfig::SWITCH_GLES EGL glapi drm_nouveau stdc++)
elseif(ALICEHUB_LINUX)
  target_link_libraries(xsystem4 PRIVATE PkgConfig::LINUX_GLES PNG::PNG Threads::Threads ${CMAKE_DL_LIBS})
  install(DIRECTORY fonts shaders DESTINATION share/alicehub/xsystem4)
else()
  target_link_libraries(xsystem4 PRIVATE GLESv3)
endif()

target_compile_options(xsystem4 PRIVATE -Wno-unused-parameter)

install(TARGETS xsystem4)
