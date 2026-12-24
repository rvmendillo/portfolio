# ReyMoodStability.dylib

Standalone iOS ARM64 dynamic library implementing a descriptive mood-stability analytics engine.

## Build

The repository workflow builds an iOS device ARM64 dylib with the macOS Xcode toolchain. The build runs automatically when files in this folder or its workflow change.

## C API

```c
char *RMSAnalyzeMoodJSON(const char *inputJSON);
void RMSFreeString(char *value);
const char *RMSVersion(void);
```

Input may be either a JSON array or an object with an `entries` array. Each entry has a mood value from 1 to 5 and either a Unix-seconds `timestamp` or an ISO-8601 `date`.

The result includes a 0–100 consistency score, average mood, daily standard deviation, average consecutive-day change, stable transitions, and a daily series for charting.

## Scoring

- 55% distribution consistency, based on standard deviation of daily average mood.
- 45% consecutive-day consistency, based on average absolute change between adjacent calendar days.
- Both components are normalized to 0–1 and combined into a 0–100 score.

This is an original descriptive metric, not Daylio's proprietary formula or a clinical assessment. The library is analytics-only: it does not read Daylio's private database, alter app entitlements, or provide a UI. A host app must pass mood records through the exported C API.
