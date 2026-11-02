DEBUG = 0
FINALPACKAGE = 1

ARCHS = arm64 arm64e

# Share the SDK and deployment targets with the PreferenceBundle.
include AxsAuraClockBuild.mk
include $(THEOS)/makefiles/common.mk

TWEAK_NAME = AxsAuraClock
AxsAuraClock_FILES = $(wildcard Hooks/*.xm Sources/*.m)
AxsAuraClock_CFLAGS = -fobjc-arc -I./Headers -I./Sources
AxsAuraClock_FRAMEWORKS = UIKit Foundation CoreFoundation
AxsAuraClock_LIBRARIES = substrate

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += AxsAuraClockPrefs
include $(THEOS_MAKE_PATH)/aggregate.mk
