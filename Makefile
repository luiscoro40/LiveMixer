ARCHS = armv7
TARGET = iphone:clang:9.3:9.3
INSTALL_TARGET_PROCESSES = SpringBoard

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = LiveMixer

LiveMixer_FILES = main.m LiveAudioEngine.mm LiveRecorder.mm MixerViewController.m LMRecordingsViewController.m
LiveMixer_FRAMEWORKS = UIKit Foundation AVFoundation AudioToolbox QuartzCore CoreGraphics
LiveMixer_CFLAGS = -fobjc-arc -O2 -fno-modules -Ivendor/lame/include
LiveMixer_CCFLAGS = -fobjc-arc -O2 -fno-modules -Ivendor/lame/include
LiveMixer_LDFLAGS = -Lvendor/lame/libmp3lame/.libs -lmp3lame -lc++ -lm -Wl,-U,__ZSt9terminatev -Wl,-U,___cxa_begin_catch -Wl,-U,_memcpy -Wl,-U,_memmove -Wl,-U,_memcmp -Wl,-U,_strchr -Wl,-U,_strncmp -Wl,-U,_memset_pattern16

include $(THEOS_MAKE_PATH)/application.mk
