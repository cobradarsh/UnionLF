TARGET = iphone:clang:16.5:15.0
# Plus build: the phone it is made for runs every process this loads into as arm64e, on RootHide.
# Upstream's values still work from the command line: ARCHS="arm64 arm64e" THEOS_PACKAGE_SCHEME=rootless
ARCHS ?= arm64e
THEOS_PACKAGE_SCHEME ?= roothide
export ARCHS THEOS_PACKAGE_SCHEME

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = AuraGlass

AuraGlass_FILES = Tweak.xm LGGlassView.m
LG_DIAGNOSTICS ?= 0
AuraGlass_CFLAGS = -fobjc-arc -DLG_ENABLE_DIAGNOSTICS=$(LG_DIAGNOSTICS)
AuraGlass_FRAMEWORKS = UIKit QuartzCore CoreImage CoreMotion

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += Preferences LiveRenderer Spotlight
include $(THEOS_MAKE_PATH)/aggregate.mk

.PHONY: test
test:
	./tests/run.sh
