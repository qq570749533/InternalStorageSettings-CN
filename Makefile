DEBUG = 0
FINALPACKAGE = 1

ARCHS = arm64e
TARGET = iphone:clang:16.5:15.0
THEOS ?= /home/user/theos

include $(THEOS)/makefiles/common.mk

# 打包后端用 dpkg-deb，control/data 两个 tar 都走 xz（dm.pl 默认 control 用 gzip）
_THEOS_PLATFORM_DPKG_DEB = $(THEOS_PROJECT_DIR)/scripts/dpkg-deb-root
_THEOS_PLATFORM_DPKG_DEB_COMPRESSION = xz

TWEAK_NAME = InternalStorageSettings_CN

InternalStorageSettings_CN_FILES = Sources/InternalStorageSettings_CN.m fishhook/fishhook.c
InternalStorageSettings_CN_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -Wno-incompatible-pointer-types
InternalStorageSettings_CN_FRAMEWORKS = Foundation UIKit
InternalStorageSettings_CN_LDFLAGS = -install_name @loader_path/.jbroot/Library/MobileSubstrate/DynamicLibraries/InternalStorageSettings_CN.dylib -dead_strip

include $(THEOS_MAKE_PATH)/tweak.mk
