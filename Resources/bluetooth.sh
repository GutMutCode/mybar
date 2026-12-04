#!/bin/sh
# Prints Bluetooth state as tab-separated lines for the MyBar bluetooth widget:
#   STATE<TAB>attrib_on|attrib_off
#   C<TAB>name<TAB>address<TAB>battery<TAB>minorType   (connected)
#   N<TAB>name<TAB>address<TAB><TAB>minorType          (paired, not connected)
system_profiler SPBluetoothDataType -json 2>/dev/null | /usr/bin/jq -r '
  .SPBluetoothDataType[0]
  | "STATE\t\(.controller_properties.controller_state)",
    ((.device_connected // [])[] | to_entries[]
      | "C\t\(.key)\t\(.value.device_address)\t\(
          [ .value
            | (.device_batteryLevelMain // empty),
              ("L " + (.device_batteryLevelLeft // empty)),
              ("R " + (.device_batteryLevelRight // empty)),
              ("C " + (.device_batteryLevelCase // empty))
          ] | join(" "))\t\(.value.device_minorType // "")"),
    ((.device_not_connected // [])[] | to_entries[]
      | "N\t\(.key)\t\(.value.device_address)\t\t\(.value.device_minorType // "")")
'
