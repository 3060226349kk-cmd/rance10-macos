if (NOT TARGET Freetype::Freetype)
  find_package(freetype CONFIG QUIET PATHS ${CMAKE_FIND_ROOT_PATH}/lib/cmake/freetype NO_DEFAULT_PATH)
endif()
if (NOT TARGET Freetype::Freetype)
  include(FetchContent)
  set(FT_DISABLE_PNG ON CACHE BOOL "Disable use of system libpng" FORCE)
  set(FT_DISABLE_HARFBUZZ ON CACHE BOOL "Disable use of harfbuzz" FORCE)
  set(FT_DISABLE_BROTLI ON CACHE BOOL "Disable use of brotli" FORCE)
  set(FT_DISABLE_BZIP2 ON CACHE BOOL "Disable use of bzip2" FORCE)
  FetchContent_Declare(
    freetype
    GIT_REPOSITORY https://github.com/freetype/freetype.git
    GIT_TAG VER-2-13-3
    GIT_SHALLOW TRUE
  )
  FetchContent_MakeAvailable(freetype)
  add_library(Freetype::Freetype ALIAS freetype)
  install(TARGETS freetype)
endif()
