#import "ModelSession.h"
#import "Schema.h"

#include <array>
#include <cerrno>
#include <fcntl.h>
#include <unistd.h>

namespace {
constexpr auto queueLabel = "Forge.ModelSession";
constexpr NSUInteger chunkBytes = 64 * 1024;
constexpr NSUInteger maxReplyBytes = 256 * 1024 * 1024;
constexpr char newline = '\n';
NSString *const nodeResource = @"node-path";
NSString *const workerPath = @"ts/viewer.ts";
NSString *const valuesKey = @"values", *const resetKey = @"reset", *const solvedKey = @"solved";
NSString *const errorKey = @"error";
NSString *const toolKey = @"tool", *const partKey = @"part";
NSString *const autoStudyKey = @"autoStudy";
NSString *const sourceKey = @"source", *const sourcePathKey = @"sourcePath", *const crankKey = @"crankDeg";
NSString *const advanceKey = @"advanceMs", *const audioRateKey = @"audioRate";
NSString *const timelineKey = @"timeline", *const sampleKey = @"sample", *const poseKey = @"pose";
NSString *const waitForModel = @"Model is updating. Run the tool again once the update finishes.";
NSString *const missingNode = @"Cannot locate Node. Rebuild the viewer to refresh its runtime path.";
NSString *const invalidRequest = @"Model dimensions must be finite numbers.";
NSString *const invalidReply = @"Invalid reply from the model process.";
NSString *const largeReply = @"The model exceeds the viewer’s mesh transfer limit.";
NSString *const closedPipe = @"Model process stopped. Reload the design to try again.";

NSDictionary *failure(NSString *message) {
    return @{errorKey: message ? message : closedPipe};
}
} // namespace

@implementation ModelSession {
    NSString *_model;
    void (^_receive)(NSDictionary *);
    NSMutableDictionary *_pending;
    NSDictionary *_preview, *_restore;
    id _crankTarget;
    NSSet<NSString *> *_liveKeys;
    BOOL _reset, _solved, _busy, _hasRequestedScene;

    dispatch_queue_t _worker;
    NSFileHandle *_input, *_output;
    NSTask *_task;
    BOOL _stopped;
}

- (instancetype)initWithModel:(NSString *)absolutePath receive:(void (^)(NSDictionary *))receive {
    if ((self = [super init])) {
        _model = [absolutePath copy];
        _receive = [receive copy];
        _worker = dispatch_queue_create(queueLabel, DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

// Launch, pipe IO and JSON parsing run on the session's serial queue.
- (NSString *)launch {
    NSBundle *bundle = NSBundle.mainBundle;
    NSURL *path = [bundle URLForResource:nodeResource withExtension:nil];
    if (!path) return missingNode;
    NSString *text = [NSString stringWithContentsOfURL:path encoding:NSUTF8StringEncoding error:nil];
    NSString *node = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!node.isAbsolutePath) return missingNode;
    NSURL *root = bundle.bundleURL.URLByDeletingLastPathComponent;
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:node];
    task.currentDirectoryURL = root;
    task.arguments = @[[root URLByAppendingPathComponent:workerPath].path, _model];
    NSPipe *input = [NSPipe pipe], *output = [NSPipe pipe];
    task.standardInput = input;
    task.standardOutput = output;
    // A broken model must not deliver SIGPIPE to the entire desktop app.
    if (fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) < 0) return closedPipe;
    NSError *error = nil;
    if (![task launchAndReturnError:&error]) return error ? error.localizedDescription : missingNode;
    @synchronized (self) {
        // A reload can retire this session while the process is launching.
        if (!_stopped) {
            _task = task;
            _input = input.fileHandleForWriting;
            _output = output.fileHandleForReading;
            return nil;
        }
    }
    if (task.running) [task terminate];
    return closedPipe;
}

- (NSDictionary *)exchange:(NSDictionary *)request {
    @synchronized (self) {
        if (_stopped) return failure(closedPipe);
    }
    if (!_input) {
        NSString *problem = [self launch];
        if (problem) return failure(problem);
    }
    if (![NSJSONSerialization isValidJSONObject:request]) return failure(invalidRequest);
    NSError *error = nil;
    NSData *body = [NSJSONSerialization dataWithJSONObject:request options:0 error:&error];
    if (!body) return failure(error.localizedDescription);
    NSMutableData *line = [body mutableCopy];
    [line appendBytes:&newline length:1];
    if (![_input writeData:line error:&error]) return failure(error.localizedDescription);

    // No second request is sent before this response, so the only delimiter
    // is at the end of the last chunk, even for multi-megabyte mesh buffers.
    // A POSIX pipe read returns as soon as bytes arrive. A Foundation read
    // may instead wait for a full chunk or EOF on this persistent stream.
    NSMutableData *reply = [NSMutableData data];
    std::array<char, chunkBytes> buffer;
    for (;;) {
        const auto count = read(_output.fileDescriptor, buffer.data(), buffer.size());
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) return failure(closedPipe);
        if (reply.length + count > maxReplyBytes) {
            [_output closeAndReturnError:nil];
            return failure(largeReply);
        }
        [reply appendBytes:buffer.data() length:count];
        if (buffer[count - 1] == newline) break;
    }
    id value = [NSJSONSerialization JSONObjectWithData:reply options:0 error:&error];
    return [value isKindOfClass:NSDictionary.class] ? value : failure(invalidReply);
}

- (void)update:(NSDictionary<NSString *, NSNumber *> *)patch reset:(BOOL)reset solved:(BOOL)solved {
    if (!_receive) return;
    if (!_pending || reset) _pending = [NSMutableDictionary dictionary];
    [_pending addEntriesFromDictionary:patch];
    _reset |= reset;
    _solved = solved;
    if (_busy) return;
    [self sendPending];
}

- (void)sendPending {
    if (_restore) {
        NSDictionary *request=_restore;
        _restore=nil;
        [self send:request completion:nil];
        return;
    }
    if (!_pending) {
        NSDictionary *request=_preview;
        _preview=nil;
        [self send:request completion:nil];
        return;
    }
    NSDictionary *request = @{valuesKey: _pending, resetKey: @(_reset), solvedKey: @(_solved),
                              timelineKey: @(_solved), autoStudyKey: @(!_hasRequestedScene)};
    _hasRequestedScene=YES;
    _pending = nil;
    _reset = NO;
    [self send:request completion:nil];
}

- (void)previewSource:(NSString *)source path:(NSString *)path {
    [self previewSource:source path:path resumeFrom:nil];
}
- (void)previewSource:(NSString *)source path:(NSString *)path resumeFrom:(NSNumber *)checkpoint {
    if (!_receive) return;
    if (checkpoint) _restore=@{sourceKey:[source copy],sourcePathKey:path,field::resumeFrom:checkpoint};
    else _preview=@{sourceKey:[source copy],sourcePathKey:path};
    if (!_busy) [self sendPending];
}
- (void)restore:(NSNumber *)checkpoint values:(NSDictionary *)patch {
    if (!_receive || !checkpoint) return;
    _crankTarget=nil;
    _restore=@{field::resumeFrom:checkpoint,valuesKey:patch};
    if (!_busy) [self sendPending];
}
- (void)setCrankTarget:(NSNumber *)degrees {
    _crankTarget=degrees ?: NSNull.null;
}
- (BOOL)advanceMilliseconds:(double)milliseconds audioRate:(double)rate {
    if (_busy || !_receive || _pending || _preview || _restore) return NO;
    NSMutableDictionary *tick=[@{advanceKey:@(milliseconds),audioRateKey:@(rate)} mutableCopy];
    if (_crankTarget) {
        tick[crankKey]=_crankTarget;
        _crankTarget=nil;
    }
    [self send:tick completion:nil];
    return YES;
}

// A tool always sees the last displayed snapshot. Never merge a file
// operation with a pending dimension edit or drop a completed export.
- (void)execute:(NSString *)tool part:(NSInteger)part sample:(NSInteger)sample pose:(NSArray *)pose completion:(void (^)(NSDictionary *))completion {
    if (_busy || !_receive) { completion(failure(waitForModel)); return; }
    NSMutableDictionary *request = [@{toolKey: tool} mutableCopy];
    if (part != NSNotFound) request[partKey] = @(part);
    if (sample != NSNotFound) request[sampleKey] = @(sample);
    if (pose) request[poseKey] = pose;
    [self send:request completion:completion];
}

// A live edit acknowledges only control values. It won't replace a mesh or
// repeat the audio that was already produced by an in-flight solver step.
- (BOOL)pendingPreservesScene:(NSDictionary *)result {
    if (!_solved || _reset || !_pending.count) return NO;
    if (!result[field::sample] && ![result[field::motion][field::live] boolValue]) return NO;
    for (NSString *key in _pending) if (![_liveKeys containsObject:key]) return NO;
    return YES;
}

- (void)send:(NSDictionary *)request completion:(void (^)(NSDictionary *))completion {
    _busy = YES;
    dispatch_async(_worker, ^{
        @autoreleasepool {
            NSDictionary *result = [self exchange:request];
            dispatch_async(dispatch_get_main_queue(), ^{
                self->_busy = NO;
                // The callback can replace the model and stop its own session.
                auto receive = self->_receive;
                if (!receive) return;
                if (result[field::controls]) {
                    NSMutableSet *keys=[NSMutableSet set];
                    for (NSDictionary *control in result[field::controls])
                        if ([control[field::live] boolValue]) [keys addObject:control[field::key]];
                    self->_liveKeys=keys;
                }
                const BOOL preview=request[sourceKey]!=nil;
                const BOOL restoring=request[field::resumeFrom]!=nil;
                if (preview || restoring) {
                    NSMutableDictionary *reply=[result mutableCopy];
                    if (preview) reply[field::preview]=request[sourcePathKey];
                    if (restoring) {
                        reply[field::resumeFrom]=request[field::resumeFrom];
                        // Never apply queued slider values to the old live edge
                        // after a rejected branch.
                        if (result[field::error]) self->_pending=nil;
                    }
                    receive(reply);
                }
                if (completion) completion(result);
                if (!self->_receive || self->_busy) return;
                if (self->_pending || self->_preview || self->_restore) {
                    const BOOL preserve=!self->_pending || [result[field::liveEdit] boolValue] || [self pendingPreservesScene:result];
                    [self sendPending];
                    if (!preserve) return;
                }
                if (!completion && !preview && !restoring) receive(result);
            });
        }
    });
}

- (void)stop {
    _receive = nil;
    _pending = nil;
    _preview = nil;
    _restore = nil;
    NSTask *task;
    @synchronized (self) {
        _stopped = YES;
        task = _task;
        _task = nil;
    }
    if (task.running) [task terminate];
}

- (void)dealloc {
    [self stop];
}
@end
