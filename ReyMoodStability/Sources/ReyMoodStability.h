#ifndef REY_MOOD_STABILITY_H
#define REY_MOOD_STABILITY_H

#ifdef __cplusplus
extern "C" {
#endif

/*
 Input JSON:
 {
   "entries": [
     {"timestamp": 1798000000, "mood": 4},
     {"date": "2026-12-23T12:00:00Z", "mood": 3}
   ]
 }
 mood must be an integer from 1 (lowest) through 5 (highest).
 timestamp is Unix seconds. date accepts ISO-8601.

 Returns a malloc-owned UTF-8 JSON string. Release it with RMSFreeString.
 The score is an informational descriptive metric, not a clinical measure.
*/
char *RMSAnalyzeMoodJSON(const char *inputJSON);
void RMSFreeString(char *value);
const char *RMSVersion(void);

#ifdef __cplusplus
}
#endif

#endif
