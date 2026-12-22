TARGET := iphone:clang:16.5:17.0
ARCHS = arm64e arm64
THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = FixMyFaceTime
FixMyFaceTime_FILES = Tweak.xm
FixMyFaceTime_CFLAGS = -fobjc-arc -Wall -Wextra
FixMyFaceTime_FRAMEWORKS = Foundation

include $(THEOS_MAKE_PATH)/tweak.mk

before-package::
	@find "$(THEOS_STAGING_DIR)" -type d -exec chmod 755 {} +
	@find "$(THEOS_STAGING_DIR)" -type f -exec chmod 644 {} +
	@find "$(THEOS_STAGING_DIR)" -type f -name '*.dylib' -exec chmod 755 {} +
	@for script in postinst postrm preinst prerm; do \
		if [ -f "$(THEOS_STAGING_DIR)/DEBIAN/$$script" ]; then chmod 755 "$(THEOS_STAGING_DIR)/DEBIAN/$$script"; fi; \
	done
