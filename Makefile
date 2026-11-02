DEBUG = 0
FINALPACKAGE = 1

ARCHS = arm64 arm64e

include AuraClock_Build.mk
include $(THEOS)/makefiles/common.mk

TWEAK_NAME = AuraClock
AuraClock_FILES = $(wildcard Hooks/*.xm Sources/*.m)
AuraClock_CFLAGS = -fobjc-arc -I./Headers -I./Sources
AuraClock_FRAMEWORKS = UIKit Foundation CoreFoundation CoreText QuartzCore
AuraClock_LIBRARIES = substrate

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += AuraClockPrefs
include $(THEOS_MAKE_PATH)/aggregate.mk
