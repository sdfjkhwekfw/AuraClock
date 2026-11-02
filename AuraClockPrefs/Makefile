include ../AuraClock_Build.mk
include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = AuraClockPrefs
AuraClockPrefs_FILES = $(wildcard *.m)
AuraClockPrefs_CFLAGS = -fobjc-arc
AuraClockPrefs_FRAMEWORKS = UIKit Foundation
AuraClockPrefs_PRIVATE_FRAMEWORKS = Preferences
AuraClockPrefs_INSTALL_PATH = /Library/PreferenceBundles

include $(THEOS_MAKE_PATH)/bundle.mk
