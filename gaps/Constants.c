// Numbers and texts that apps look up by name.
#include <CoreFoundation/CoreFoundation.h>
#include <stdint.h>

#define NUMBER(variable, name, value) extern const uint32_t variable __asm__(name); __attribute__((used)) const uint32_t variable = value;

// Cases of iOS 17's PHPickerConfiguration.Selection. iOS 16 has "default" (0) and "ordered" (1); a picker that is always there and
// reports each choice becomes one that reports the choices when it is closed.
NUMBER(continuous, "_$s8PhotosUI21PHPickerConfigurationV9SelectionO10continuousyA2EmFWC", 0)
NUMBER(continuousAndOrdered, "_$s8PhotosUI21PHPickerConfigurationV9SelectionO20continuousAndOrderedyA2EmFWC", 1)

// Calendar.Component.isLeapMonth: iOS 16 tells about the leap month whenever it is asked for the month (2).
NUMBER(isLeapMonth, "_$s10Foundation8CalendarV9ComponentO11isLeapMonthyA2EmFWC", 2)

// PKInkingTool.InkType.monoline: iOS 16's pen (0) comes closest to a pen whose line is equally wide everywhere.
NUMBER(monoline, "_$s9PencilKit12PKInkingToolV7InkTypeO8monolineyA2EmFWC", 0)

// Texts. Nothing in iOS 16 answers to them: it knows no such notification, camera, kind of health data, menu or picture.
#define TEXT(name, value) extern const CFStringRef name; __attribute__((used)) const CFStringRef name = CFSTR(value);
#define SAME(name) TEXT(name, #name)
SAME(AVAudioApplicationInputMuteStateChangeNotification)
SAME(AVAudioApplicationMuteStateKey)
SAME(AVCaptureDeviceTypeExternal)
SAME(HKQuantityTypeIdentifierCyclingCadence)
SAME(HKQuantityTypeIdentifierCyclingFunctionalThresholdPower)
SAME(HKQuantityTypeIdentifierCyclingPower)
SAME(HKQuantityTypeIdentifierCyclingSpeed)
SAME(HKQuantityTypeIdentifierDistanceCrossCountrySkiing)
SAME(HKQuantityTypeIdentifierDistancePaddleSports)
SAME(HKQuantityTypeIdentifierDistanceRowing)
SAME(HKQuantityTypeIdentifierDistanceSkatingSports)
SAME(HKQuantityTypeIdentifierEstimatedWorkoutEffortScore)
SAME(HKQuantityTypeIdentifierPhysicalEffort)
SAME(HKQuantityTypeIdentifierTimeInDaylight)
SAME(HKQuantityTypeIdentifierWorkoutEffortScore)
SAME(NSDeviceCertificationiPhonePerformanceGaming)
SAME(kCGImageAuxiliaryDataInfoColorSpace)
SAME(kCGImageAuxiliaryDataTypeISOGainMap)
TEXT(UIMenuAutoFill, "com.apple.menu.autofill")
TEXT(UITextContentTypeCreditCardName, "cc-name")
TEXT(UITextItemTagAttributeName, "UITextItemTag")
