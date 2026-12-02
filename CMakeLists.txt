cmake_minimum_required(VERSION 3.16)
project(IntelPowerMonitor VERSION 0.1.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
if(NOT CMAKE_BUILD_TYPE)
  set(CMAKE_BUILD_TYPE Release)
endif()

add_compile_options(-Wall -Wextra -Wno-unused-parameter)

set(IPM_CORE_SOURCES
  src/backend.cpp
  src/backend_kext.cpp
  src/backend_demo.cpp
  src/backend_pcm.cpp
  src/cpu_db.cpp
  src/sampler.cpp
  src/ipm_api.cpp
  src/selftest.cpp
)

add_library(ipmcore STATIC ${IPM_CORE_SOURCES})
target_include_directories(ipmcore PUBLIC ${CMAKE_CURRENT_SOURCE_DIR}/include)
target_include_directories(ipmcore PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/src)

if(APPLE)
  find_library(IOKIT_FRAMEWORK IOKit REQUIRED)
  find_library(COREFOUNDATION_FRAMEWORK CoreFoundation REQUIRED)
  target_link_libraries(ipmcore PUBLIC ${IOKIT_FRAMEWORK} ${COREFOUNDATION_FRAMEWORK})
endif()

add_executable(ipm-cli src/cli_main.cpp)
target_link_libraries(ipm-cli PRIVATE ipmcore)

enable_testing()
add_test(NAME ipm_selftest COMMAND ipm-cli --selftest)

install(TARGETS ipm-cli RUNTIME DESTINATION bin)
install(TARGETS ipmcore ARCHIVE DESTINATION lib)
install(FILES include/ipm.h DESTINATION include)
