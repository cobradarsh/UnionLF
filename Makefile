# Clear All: Theos build (macOS + roothide/theos, see .github/workflows/build.yml)
#
# ClearAll.dylib goes into SpringBoard, an arm64e platform process: build on macOS with Xcode's
# clang, which tags the arm64e slice with the versioned ptrauth ABI (0x80000002). CI refuses to
# package anything else (tools/verify_dylib.py). The app (app/) only gives the Home Screen its icon.
THEOS_PACKAGE_SCHEME ?= roothide
ARCHS = arm64 arm64e
TARGET := iphone:clang:16.5:15.0
INSTALL_TARGET_PROCESSES = SpringBoard

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = ClearAll

ClearAll_FILES = Tweak.m ClearAllCore.m ClearAllEngine.m ClearAllHooks.m ClearAllUI.m ClearAllArt.m ClearAllDebug.m
ClearAll_CFLAGS = -fobjc-arc -Wno-deprecated-declarations
ClearAll_FRAMEWORKS = UIKit Foundation CoreGraphics QuartzCore
# Nothing is hooked through a hooking library (ClearAllHook in ClearAllCore.m uses the runtime),
# so the dylib links iOS's own libraries only.
ClearAll_USE_SUBSTRATE = 0
ClearAll_LDFLAGS = -Wl,-dead_strip_dylibs

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += app
include $(THEOS_MAKE_PATH)/aggregate.mk
