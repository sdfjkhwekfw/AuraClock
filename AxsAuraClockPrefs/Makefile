include ../AxsAuraClockBuild.mk
include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = AxsAuraClockPrefs
AxsAuraClockPrefs_FILES = $(wildcard *.m)
AxsAuraClockPrefs_CFLAGS = -fobjc-arc -I../Sources
AxsAuraClockPrefs_FRAMEWORKS = UIKit Foundation CoreFoundation
AxsAuraClockPrefs_PRIVATE_FRAMEWORKS = Preferences
AxsAuraClockPrefs_INSTALL_PATH = /Library/PreferenceBundles

include $(THEOS_MAKE_PATH)/bundle.mk
