TARGET := iphone:clang:10.3:5.0
ARCHS := armv7 arm64
THEOS_PLATFORM_DEB_COMPRESSION_TYPE := gzip
PACKAGE_VERSION := $(THEOS_PACKAGE_BASE_VERSION)

include $(THEOS)/makefiles/common.mk

# 0 na poczatku nazwy, zeby zaladowac sie przed TubeRepair (leci alfabetycznie)
TWEAK_NAME = 0VidWaveSignIn
0VidWaveSignIn_FILES = Tweak.m
0VidWaveSignIn_CFLAGS = -fno-objc-arc -Wall
0VidWaveSignIn_FRAMEWORKS = Foundation UIKit

include $(THEOS_MAKE_PATH)/tweak.mk
