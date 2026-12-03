# The Clear All app: an arm64 app in /Applications of the jailbreak root, registered with uicache by
# the package's postinst. `override` keeps the top level's "arm64 arm64e" (given on the command line
# in CI) away from it: a third-party arm64e app has no business on iOS 16.
TARGET := iphone:clang:16.5:15.0
override ARCHS = arm64

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = ClearAllApp

ClearAllApp_FILES = main.m
ClearAllApp_FRAMEWORKS = UIKit Foundation
ClearAllApp_CFLAGS = -fobjc-arc
ClearAllApp_CODESIGN_FLAGS = -Sentitlements.plist

include $(THEOS_MAKE_PATH)/application.mk
