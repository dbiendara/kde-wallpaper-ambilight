cmake_minimum_required(VERSION 3.16)
project(kandomiddleclick LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)
set(QT_MAJOR_VERSION 6)

find_package(ECM REQUIRED NO_MODULE)
set(CMAKE_MODULE_PATH ${ECM_MODULE_PATH})

include(KDEInstallDirs)
include(KDECMakeSettings)
include(KDECompilerSettings NO_POLICY_SCOPE)
set(CMAKE_LIBRARY_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin")

find_package(Qt6 REQUIRED COMPONENTS Core Gui Widgets)
find_package(KF6 REQUIRED COMPONENTS CoreAddons Config)
find_package(Plasma REQUIRED)

kcoreaddons_add_plugin(de.dennis.kandomiddleclick
    SOURCES
        kandomiddleclick.h
        kandomiddleclick.cpp
    INSTALL_NAMESPACE "plasma/containmentactions"
)

target_link_libraries(de.dennis.kandomiddleclick
    Qt6::Core
    Qt6::Gui
    Qt6::Widgets
    KF6::CoreAddons
    KF6::ConfigCore
    Plasma::Plasma
)
