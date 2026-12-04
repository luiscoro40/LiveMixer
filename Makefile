ARCHS = armv7
TARGET = iphone:clang:9.3:9.3
INSTALL_TARGET_PROCESSES = SpringBoard

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = LiveMixer

LiveMixer_FILES = main.m LiveAudioEngine.mm MixerViewController.m
LiveMixer_FRAMEWORKS = UIKit Foundation AVFoundation AudioToolbox QuartzCore CoreGraphics
LiveMixer_CFLAGS = -fobjc-arc -O2 -fno-modules
LiveMixer_CCFLAGS = -fobjc-arc -O2 -fno-modules
LiveMixer_LDFLAGS = -lc++ -lm -Wl,-U,__ZSt9terminatev -Wl,-U,___cxa_begin_catch -Wl,-U,_memcpy -Wl,-U,_memmove

include $(THEOS_MAKE_PATH)/application.mk
