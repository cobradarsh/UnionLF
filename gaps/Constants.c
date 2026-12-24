// Numbers that apps look up by name.
#include <stdint.h>

#define NUMBER(variable, name, value) extern const uint32_t variable __asm__(name); __attribute__((used)) const uint32_t variable = value;

// Cases of iOS 17's PHPickerConfiguration.Selection. iOS 16 has "default" (0) and "ordered" (1); a picker that is always there and
// reports each choice becomes one that reports the choices when it is closed.
NUMBER(continuous, "_$s8PhotosUI21PHPickerConfigurationV9SelectionO10continuousyA2EmFWC", 0)
NUMBER(continuousAndOrdered, "_$s8PhotosUI21PHPickerConfigurationV9SelectionO20continuousAndOrderedyA2EmFWC", 1)

// Calendar.Component.isLeapMonth: iOS 16 tells about the leap month whenever it is asked for the month (2).
NUMBER(isLeapMonth, "_$s10Foundation8CalendarV9ComponentO11isLeapMonthyA2EmFWC", 2)
