cmake_minimum_required(VERSION 3.22.1)
project(lingox_crash LANGUAGES CXX)

add_library(lingox_crash SHARED crash_handler.cpp)
target_compile_features(lingox_crash PRIVATE cxx_std_17)
target_link_libraries(lingox_crash PRIVATE log dl)
