# Stage 1 test: CMake generating for Ninja, C++23 with libc++.
cmake_minimum_required(VERSION 3.20)
project(qxd_cmake CXX)
set(CMAKE_CXX_STANDARD 23)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
add_executable(hello-cmake main.cpp)
