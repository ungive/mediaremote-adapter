// Copyright (c) 2026 Ayman Bagabas
// This file is licensed under the BSD 3-Clause License.

#import <Foundation/Foundation.h>
#import <dispatch/dispatch.h>

#import "MediaRemoteAdapter.h"
#import "adapter/env.h"
#import "adapter/globals.h"
#import "test/NowPlayingTest.h"
#import "utility/helpers.h"

#define LIST_TIMEOUT_MILLIS 2000

void adapter_list() {
    MediaRemote *mr = g_mediaRemote;
    if (!mr.getNowPlayingClients || !mr.nowPlayingClientGetBundleIdentifier ||
        !mr.nowPlayingClientGetProcessIdentifier || !mr.getLocalOrigin ||
        !mr.nowPlayingPlayerPathCreate || !mr.getNowPlayingInfoForPlayer) {
        fail(@"Listing applications is not supported on this system");
    }

    NSString *human_readable_option = getEnvOption(@"human-readable");
    const bool human_readable = human_readable_option != nil;

    __block NSArray *clients = nil;
    __block int nowPlayingPID = 0;
    dispatch_group_t group = dispatch_group_create();
    dispatch_group_enter(group);
    mr.getNowPlayingClients(g_serialdispatchQueue, ^(NSArray *result) {
      clients = [result copy];
      dispatch_group_leave(group);
    });
    // This is the process identifier that get reports.
    dispatch_group_enter(group);
    mr.getNowPlayingApplicationPID(g_serialdispatchQueue, ^(int pid) {
      nowPlayingPID = pid;
      dispatch_group_leave(group);
    });
    dispatch_time_t timeout =
        dispatch_time(DISPATCH_TIME_NOW, LIST_TIMEOUT_MILLIS * NSEC_PER_MSEC);
    if (dispatch_group_wait(group, timeout) != 0) {
        fail(@"Reading now playing clients timed out");
    }

    NSMutableArray *results = [NSMutableArray array];
    for (id client in clients) {
        NSString *clientBundleID =
            (__bridge NSString *)mr.nowPlayingClientGetBundleIdentifier(client);
        NSString *parentBundleID = nil;
        if ([client
                respondsToSelector:@selector(
                                       parentApplicationBundleIdentifier)]) {
            parentBundleID = [client
                performSelector:@selector(parentApplicationBundleIdentifier)];
        }
        // The test client is not an actual now playing application.
        if ([clientBundleID isEqualToString:@(TEST_CLIENT_BUNDLE_ID)] ||
            [parentBundleID isEqualToString:@(TEST_CLIENT_BUNDLE_ID)]) {
            continue;
        }
        id playerPath = (__bridge_transfer id)mr.nowPlayingPlayerPathCreate(
            mr.getLocalOrigin(), client, nil);
        if (!playerPath) {
            continue;
        }
        __block NSDictionary *information = nil;
        dispatch_semaphore_t informationRead = dispatch_semaphore_create(0);
        mr.getNowPlayingInfoForPlayer(playerPath, false, g_serialdispatchQueue,
                                      ^(NSDictionary *result, id artwork) {
                                        information = [result copy];
                                        dispatch_semaphore_signal(
                                            informationRead);
                                      });
        // The information is only used to skip the test client, so a client
        // that does not answer in time is still listed.
        if (dispatch_semaphore_wait(informationRead, timeout) == 0) {
            // The test client is an executable without a bundle, so it can
            // only be recognized by the service identifier that it publishes.
            NSString *serviceIdentifier =
                information[kMRMediaRemoteNowPlayingInfoServiceIdentifier];
            if ([serviceIdentifier isEqualToString:@(TEST_CLIENT_BUNDLE_ID)]) {
                continue;
            }
        }

        NSString *displayName = nil;
        if ([client respondsToSelector:@selector(displayName)]) {
            displayName = [client performSelector:@selector(displayName)];
        }
        int pid = mr.nowPlayingClientGetProcessIdentifier(client);

        NSMutableDictionary *data = [NSMutableDictionary dictionary];
        if (clientBundleID) {
            data[kMRABundleIdentifier] = clientBundleID;
        }
        data[kMRAParentApplicationBundleIdentifier] =
            parentBundleID ? parentBundleID : [NSNull null];
        if (pid > 0) {
            data[kMRAProcessIdentifier] = @(pid);
        }
        if (displayName) {
            data[kMRADisplayName] = displayName;
        }
        data[kMRANowPlaying] = pid > 0 && pid == nowPlayingPID ? @YES : @NO;
        [results addObject:data];
    }

    NSString *resultStr = serializeJsonDictionarySafe(results, human_readable);
    if (!resultStr) {
        fail(@"Failed to serialize now playing applications");
    }
    printOut(resultStr);
}

extern void adapter_list_env() { adapter_list(); }
