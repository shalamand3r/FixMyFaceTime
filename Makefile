TARGET := iphone:clang:16.5:17.0
ARCHS = arm64e arm64
THEOS_PACKAGE_SCHEME = rootless

# sign ad-hoc, theos' default (ldid -S) leaves that flag out, and newer iphones
# on ios 17 expect it, so the jailbreak has to add it when the tweak loads
TARGET_CODESIGN = codesign
TARGET_CODESIGN_FLAGS = -f -s -

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = FixMyFaceTime
FixMyFaceTime_FILES = Tweak.xm
FixMyFaceTime_CFLAGS = -fobjc-arc -Wall -Wextra
FixMyFaceTime_FRAMEWORKS = Foundation Network

include $(THEOS_MAKE_PATH)/tweak.mk

before-package::
	@chmod -R u=rwX,go=rX "$(THEOS_STAGING_DIR)"
