cmake_minimum_required(VERSION 3.16)
project(neurosense_nn_cpp VERSION 0.1.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

if(NOT CMAKE_BUILD_TYPE)
  set(CMAKE_BUILD_TYPE Release)
endif()

add_library(neurosense_nn STATIC src/nn.cpp)
target_include_directories(neurosense_nn PUBLIC ${CMAKE_CURRENT_SOURCE_DIR}/include)
target_compile_options(neurosense_nn PRIVATE -Wall -Wextra -Wpedantic)

add_executable(infer tools/infer.cpp)
target_link_libraries(infer PRIVATE neurosense_nn)

enable_testing()
add_executable(test_engine ${CMAKE_CURRENT_SOURCE_DIR}/../../tests/cpp/test_engine.cpp)
target_link_libraries(test_engine PRIVATE neurosense_nn)
target_compile_options(test_engine PRIVATE -Wall -Wextra -Wpedantic)
target_compile_definitions(test_engine PRIVATE
  NS_FIXTURES_DIR="${CMAKE_CURRENT_SOURCE_DIR}/../../tests/fixtures")

add_test(NAME cpp_engine_unit COMMAND test_engine)

# Cross-language parity: compare C++ predictions with the Python-generated fixture.
add_test(
  NAME cpp_parity
  COMMAND infer
          ${CMAKE_CURRENT_SOURCE_DIR}/../../tests/fixtures/model_parity.json
          ${CMAKE_CURRENT_SOURCE_DIR}/../../tests/fixtures/inputs_parity.json
)
