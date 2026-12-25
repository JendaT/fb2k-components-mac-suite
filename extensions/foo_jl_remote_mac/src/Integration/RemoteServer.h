//
//  RemoteServer.h
//  foo_jl_remote_mac
//
//  HTTP listener (Network.framework) that serves the web UI and the JSON API.
//  One request per connection; requests are parsed and access-checked on the
//  server queue, player work runs on the main thread (remote/PlayerApi.h).
//

#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Posted on the main thread whenever statusText changes.
extern NSString* const RemoteServerStatusChangedNotification;

@interface RemoteServer : NSObject

+ (instancetype)shared;

// Starts, restarts or stops the listener to match the current config.
// Main thread only.
- (void)applyConfig;

// Stops the listener. Main thread only.
- (void)stop;

// Stops the listener for good at app quit; requests still in flight are
// answered with 503 instead of touching playback services. Main thread only.
- (void)shutdown;

// Human-readable listener state, e.g. "Listening on port 8890".
@property (nonatomic, readonly, copy) NSString *statusText;

// True while the listener is accepting connections.
@property (nonatomic, readonly) BOOL isListening;

// Links a phone on the local network can open, one per active private IPv4
// interface address of this Mac: http://<ip>:<port>/#k=<pairing token>.
// Wi-Fi and Ethernet (en*) come first; VM bridge, VPN and peer-to-peer
// interfaces are left out. Creates the pairing token when there is none yet.
// Main thread only.
- (NSArray<NSString *> *)localURLs;

// Stores a new random pairing token and applies it at once: every paired
// phone has to scan the QR code again. Main thread only.
- (void)resetPairingToken;

@end

NS_ASSUME_NONNULL_END
