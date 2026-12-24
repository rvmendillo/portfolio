#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "../Sources/ReyMoodStability.h"

int main(void) {
    const char *input =
      "{\"entries\":["
      "{\"date\":\"2026-12-20\",\"mood\":4},"
      "{\"date\":\"2026-12-21\",\"mood\":4},"
      "{\"date\":\"2026-12-22\",\"mood\":4},"
      "{\"date\":\"2026-12-23\",\"mood\":4}]}";
    char *result = RMSAnalyzeMoodJSON(input);
    assert(result != NULL);
    assert(strstr(result, "\"score\":100") != NULL);
    puts(result);
    RMSFreeString(result);
    return 0;
}
