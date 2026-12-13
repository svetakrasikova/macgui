# Builds the RevBayes sources into a single static library (librevbayes.a)
# that the macgui Xcode project links against.
#
# The RevBayes checkout is only read, never written to: everything generated
# lives in the build directory. Normally run through scripts/build-revbayes.sh.

cmake_minimum_required(VERSION 3.16)
project(RevBayesCore C CXX)

if(NOT REVBAYES_DIR)
  message(FATAL_ERROR "Pass -DREVBAYES_DIR=<path to a RevBayes checkout>")
endif()
set(RB_SRC "${REVBAYES_DIR}/src")
if(NOT EXISTS "${RB_SRC}/revlanguage/main.cpp")
  message(FATAL_ERROR "'${REVBAYES_DIR}' does not look like a RevBayes checkout")
endif()

set(CMAKE_CXX_STANDARD 23)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
if(NOT CMAKE_BUILD_TYPE)
  set(CMAKE_BUILD_TYPE Release)
endif()

# Same warning suppressions as RevBayes' own build.
add_compile_options(-Wno-sign-compare -Wno-unknown-pragmas -Wno-reorder -Wno-unused-variable)
# (The architecture that is built for is the one asked for with
# CMAKE_OSX_ARCHITECTURES, which need not be the one of this machine.)
set(RB_ARCH "${CMAKE_SYSTEM_PROCESSOR}")
if(CMAKE_OSX_ARCHITECTURES)
  set(RB_ARCH "${CMAKE_OSX_ARCHITECTURES}")
endif()
if(RB_ARCH MATCHES "^arm|aarch64")
  add_definitions(-DRB_ARM)
else()
  add_compile_options(-msse -msse2 -msse3)
endif()

if(NOT BOOST_INCLUDEDIR)
  message(FATAL_ERROR "Pass -DBOOST_INCLUDEDIR=<directory containing boost/version.hpp>")
endif()

# Every file under libs, core and revlanguage is a source, as in RevBayes'
# regenerate.sh. CONFIGURE_DEPENDS re-globs when files are added or removed.
file(GLOB_RECURSE RB_SOURCES CONFIGURE_DEPENDS
  "${RB_SRC}/libs/*.cpp" "${RB_SRC}/libs/*.c"
  "${RB_SRC}/core/*.cpp"
  "${RB_SRC}/revlanguage/*.cpp")
# The GUI is the executable, and the version stamp is generated below.
list(REMOVE_ITEM RB_SOURCES
  "${RB_SRC}/revlanguage/main.cpp"
  "${RB_SRC}/revlanguage/utils/GitVersion.cpp")

# RevBayes includes its headers by bare file name, so every source directory
# is an include directory.
file(GLOB_RECURSE RB_HEADERS CONFIGURE_DEPENDS
  "${RB_SRC}/libs/*.h" "${RB_SRC}/libs/*.hpp"
  "${RB_SRC}/core/*.h"
  "${RB_SRC}/revlanguage/*.h")
set(RB_INCLUDE_DIRS "")
foreach(header ${RB_HEADERS})
  get_filename_component(dir "${header}" DIRECTORY)
  list(APPEND RB_INCLUDE_DIRS "${dir}")
endforeach()
list(REMOVE_DUPLICATES RB_INCLUDE_DIRS)
list(SORT RB_INCLUDE_DIRS)

# Version stamp.
find_package(Git QUIET)
set(RB_GIT_SHA "unknown")
set(RB_GIT_BRANCH "unknown")
if(GIT_FOUND)
  execute_process(COMMAND "${GIT_EXECUTABLE}" describe --abbrev=6 --always
    WORKING_DIRECTORY "${REVBAYES_DIR}" OUTPUT_VARIABLE RB_GIT_SHA
    OUTPUT_STRIP_TRAILING_WHITESPACE ERROR_QUIET)
  execute_process(COMMAND "${GIT_EXECUTABLE}" rev-parse --abbrev-ref HEAD
    WORKING_DIRECTORY "${REVBAYES_DIR}" OUTPUT_VARIABLE RB_GIT_BRANCH
    OUTPUT_STRIP_TRAILING_WHITESPACE ERROR_QUIET)
endif()
string(TIMESTAMP RB_BUILD_DATE "%Y-%m-%d")
file(WRITE "${CMAKE_BINARY_DIR}/GitVersion.cpp.in"
"#include \"GitVersion.h\"
const char *build_git_sha = \"@RB_GIT_SHA@\";
const char *build_date = \"@RB_BUILD_DATE@\";
const char *build_git_branch = \"@RB_GIT_BRANCH@\";
")
configure_file("${CMAKE_BINARY_DIR}/GitVersion.cpp.in" "${CMAKE_BINARY_DIR}/GitVersion.cpp" @ONLY)

add_library(revbayes STATIC ${RB_SOURCES} "${CMAKE_BINARY_DIR}/GitVersion.cpp")
target_include_directories(revbayes PRIVATE ${RB_INCLUDE_DIRS})
target_include_directories(revbayes SYSTEM PRIVATE "${BOOST_INCLUDEDIR}")

# The help pages, which newer versions of RevBayes compile into the program:
# RbHelpDatabase.cpp includes them as RbHelpText.inc. The file is made in the
# build directory, as RevBayes' own build does, from the pages in help/md.
if(EXISTS "${REVBAYES_DIR}/help/embed_help.cmake")
  file(GLOB RB_HELP_PAGES CONFIGURE_DEPENDS "${REVBAYES_DIR}/help/md/*.md")
  set(RB_HELP_TEXT "${CMAKE_BINARY_DIR}/generated/RbHelpText.inc")
  add_custom_command(OUTPUT "${RB_HELP_TEXT}"
    COMMAND "${CMAKE_COMMAND}" "-DHELP_DIR=${REVBAYES_DIR}/help/md" "-DOUT=${RB_HELP_TEXT}" -P "${REVBAYES_DIR}/help/embed_help.cmake"
    DEPENDS ${RB_HELP_PAGES} "${REVBAYES_DIR}/help/embed_help.cmake")
  add_custom_target(rb-help-text DEPENDS "${RB_HELP_TEXT}")
  add_dependencies(revbayes rb-help-text)
  target_include_directories(revbayes PRIVATE "${CMAKE_BINARY_DIR}/generated")
endif()
