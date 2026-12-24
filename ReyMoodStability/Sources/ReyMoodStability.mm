#import <Foundation/Foundation.h>
#import <dispatch/dispatch.h>
#include "ReyMoodStability.h"
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <map>
#include <string>
#include <vector>
#include <algorithm>

namespace {
struct Sample {
    double timestamp;
    int mood;
};

static bool parseDate(id value, double &timestamp) {
    if ([value isKindOfClass:[NSNumber class]]) {
        timestamp = [(NSNumber *)value doubleValue];
        return std::isfinite(timestamp);
    }
    if (![value isKindOfClass:[NSString class]]) return false;

    NSString *text = (NSString *)value;
    static NSArray<NSString *> *formats;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        formats = @[
            @"yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX",
            @"yyyy-MM-dd'T'HH:mm:ssXXXXX",
            @"yyyy-MM-dd"
        ];
    });

    for (NSString *format in formats) {
        NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
        formatter.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
        formatter.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
        formatter.dateFormat = format;
        NSDate *date = [formatter dateFromString:text];
        if (date) {
            timestamp = date.timeIntervalSince1970;
            return true;
        }
    }
    return false;
}

static double clamp01(double x) {
    return std::max(0.0, std::min(1.0, x));
}

static NSString *jsonString(NSDictionary *object) {
    NSError *error = nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:object
                                                   options:NSJSONWritingPrettyPrinted
                                                     error:&error];
    if (!data || error) return @"{\"error\":\"serialization_failed\"}";
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]
        ?: @"{\"error\":\"encoding_failed\"}";
}
}

extern "C" char *RMSAnalyzeMoodJSON(const char *inputJSON) {
    @autoreleasepool {
        if (!inputJSON) {
            const char *err = "{\"error\":\"null_input\"}";
            char *out = (char *)std::malloc(std::strlen(err) + 1);
            if (out) std::strcpy(out, err);
            return out;
        }

        NSData *input = [[NSString stringWithUTF8String:inputJSON]
                         dataUsingEncoding:NSUTF8StringEncoding];
        NSError *error = nil;
        id root = input ? [NSJSONSerialization JSONObjectWithData:input
                                                           options:NSJSONReadingFragmentsAllowed
                                                             error:&error] : nil;
        id rawEntries = [root isKindOfClass:[NSArray class]]
            ? root
            : ([root isKindOfClass:[NSDictionary class]] ? root[@"entries"] : nil);

        if (![rawEntries isKindOfClass:[NSArray class]]) {
            NSString *err = @"{\"error\":\"expected_entries_array\"}";
            char *out = (char *)std::malloc([err lengthOfBytesUsingEncoding:NSUTF8StringEncoding] + 1);
            if (out) std::strcpy(out, err.UTF8String);
            return out;
        }

        std::vector<Sample> samples;
        for (id item in (NSArray *)rawEntries) {
            if (![item isKindOfClass:[NSDictionary class]]) continue;
            NSDictionary *entry = (NSDictionary *)item;
            id moodValue = entry[@"mood"];
            id dateValue = entry[@"timestamp"] ?: entry[@"date"];
            if (![moodValue respondsToSelector:@selector(integerValue)] || !dateValue) continue;

            int mood = [moodValue intValue];
            double timestamp = 0;
            if (mood < 1 || mood > 5 || !parseDate(dateValue, timestamp)) continue;
            samples.push_back({timestamp, mood});
        }

        std::sort(samples.begin(), samples.end(),
                  [](const Sample &a, const Sample &b) { return a.timestamp < b.timestamp; });

        if (samples.empty()) {
            NSDictionary *empty = @{
                @"version": @"1.0.0",
                @"count": @0,
                @"score": [NSNull null],
                @"status": @"insufficient_data",
                @"message": @"No valid mood entries. Supply mood values from 1 to 5 with a date or Unix timestamp."
            };
            NSData *data = [NSJSONSerialization dataWithJSONObject:empty options:0 error:nil];
            NSString *str = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"{}";
            char *out = (char *)std::malloc([str lengthOfBytesUsingEncoding:NSUTF8StringEncoding] + 1);
            if (out) std::strcpy(out, str.UTF8String);
            return out;
        }

        // Collapse multiple entries on the same UTC day into one daily mean.
        std::map<long long, std::pair<double, int>> days;
        for (const auto &s : samples) {
            long long day = (long long)std::floor(s.timestamp / 86400.0);
            auto &bucket = days[day];
            bucket.first += s.mood;
            bucket.second += 1;
        }

        std::vector<double> daily;
        std::vector<long long> dayKeys;
        for (const auto &kv : days) {
            dayKeys.push_back(kv.first);
            daily.push_back(kv.second.first / kv.second.second);
        }

        double mean = 0;
        for (double x : daily) mean += x;
        mean /= daily.size();

        double variance = 0;
        for (double x : daily) variance += (x - mean) * (x - mean);
        variance /= daily.size();
        double stddev = std::sqrt(variance);

        double avgDelta = 0;
        int transitions = 0;
        int stableTransitions = 0;
        for (size_t i = 1; i < daily.size(); ++i) {
            // Only compare consecutive calendar days; gaps are not treated as transitions.
            if (dayKeys[i] - dayKeys[i - 1] == 1) {
                double delta = std::fabs(daily[i] - daily[i - 1]);
                avgDelta += delta;
                transitions++;
                if (delta <= 0.75) stableTransitions++;
            }
        }
        if (transitions > 0) avgDelta /= transitions;

        // A transparent descriptive index: 55% distribution consistency,
        // 45% day-to-day consistency. Both components are normalized to 0..1.
        double distributionConsistency = 1.0 - clamp01(stddev / 2.0);
        double transitionConsistency = transitions > 0
            ? 1.0 - clamp01(avgDelta / 4.0)
            : distributionConsistency;
        int score = (int)std::round(100.0 *
            (0.55 * distributionConsistency + 0.45 * transitionConsistency));
        score = std::max(0, std::min(100, score));

        NSMutableArray *dailyPoints = [NSMutableArray array];
        for (size_t i = 0; i < daily.size(); ++i) {
            NSDate *date = [NSDate dateWithTimeIntervalSince1970:(double)dayKeys[i] * 86400.0];
            NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
            formatter.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
            formatter.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
            formatter.dateFormat = @"yyyy-MM-dd";
            [dailyPoints addObject:@{
                @"date": [formatter stringFromDate:date],
                @"averageMood": @(std::round(daily[i] * 100.0) / 100.0)
            }];
        }

        NSString *status = score >= 80 ? @"very_consistent" :
                           score >= 60 ? @"moderately_consistent" :
                           score >= 40 ? @"variable" : @"highly_variable";

        NSDictionary *result = @{
            @"version": @"1.0.0",
            @"status": status,
            @"score": @(score),
            @"count": @(samples.size()),
            @"daysTracked": @(daily.size()),
            @"meanMood": @(std::round(mean * 100.0) / 100.0),
            @"dailyStandardDeviation": @(std::round(stddev * 100.0) / 100.0),
            @"averageDayToDayChange": @(std::round(avgDelta * 100.0) / 100.0),
            @"stableDayTransitions": @(stableTransitions),
            @"dayTransitions": @(transitions),
            @"dailySeries": dailyPoints,
            @"method": @"55% daily-distribution consistency + 45% consecutive-day consistency; mood scale 1-5",
            @"clinicalDisclaimer": @"Descriptive self-tracking metric only; not a diagnosis or clinical assessment."
        };

        NSString *str = jsonString(result);
        NSData *bytes = [str dataUsingEncoding:NSUTF8StringEncoding];
        char *out = (char *)std::malloc(bytes.length + 1);
        if (out) {
            std::memcpy(out, bytes.bytes, bytes.length);
            out[bytes.length] = '\0';
        }
        return out;
    }
}

extern "C" void RMSFreeString(char *value) {
    if (value) std::free(value);
}

extern "C" const char *RMSVersion(void) {
    return "1.0.0";
}
