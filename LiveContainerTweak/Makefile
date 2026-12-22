SDK := iphoneos
ARCHS := arm64
TARGET := iphone:clang:latest:15.0
INSTALL_TARGET_PROCESSES :=

include $(THEOS)/makefiles/common.mk

TWEAK_NAME := JoyBridge
JoyBridge_FILES := JoyBridgeTweak.m
JoyBridge_CFLAGS := -fobjc-arc -Wno-deprecated-declarations
JoyBridge_FRAMEWORKS := Foundation UIKit CoreBluetooth GameController
JoyBridge_LIBRARIES := objc
include $(THEOS_MAKE_PATH)/tweak.mk
