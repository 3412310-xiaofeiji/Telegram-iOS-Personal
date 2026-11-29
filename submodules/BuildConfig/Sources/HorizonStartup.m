#import <BuildConfig/BuildConfig.h>
#import <BuildConfig/HorizonStoragePolicy.h>

// No profile parsing, entitlement guessing, account paths, or secret values in diagnostics.
static NSString *HorizonConfiguredGroup(void) {
    id value = NSBundle.mainBundle.infoDictionary[@"HorizonAppGroupIdentifier"];
    if (![value isKindOfClass:NSString.class] || ![value hasPrefix:@"group."] || [value length] <= 6) {
        return nil;
    }
    return value;
}

static NSURL *HorizonPolicyDirectory(void) {
    NSURL *library = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    return [library URLByAppendingPathComponent:@"HorizonStartup" isDirectory:YES];
}

static NSURL *HorizonPinURL(void) {
    return [HorizonPolicyDirectory() URLByAppendingPathComponent:@"storage-selection-v1.txt"];
}

static NSString *HorizonPin(void) {
    return [NSString stringWithContentsOfURL:HorizonPinURL() encoding:NSUTF8StringEncoding error:NULL];
}

static NSString *HorizonSharingToken(NSString *group, NSString *bundleId) {
    return [NSString stringWithFormat:@"v1:%@:%@:%@", group, bundleId, NSBundle.mainBundle.infoDictionary[@"CFBundleVersion"] ?: @"unknown"];
}

@implementation BuildConfig (HorizonStartup)

+ (NSString *)appGroupIdentifierForBaseAppBundleId:(NSString *)baseAppBundleId {
    return HorizonConfiguredGroup() ?: [@"group." stringByAppendingString:baseAppBundleId];
}

+ (NSURL *)sharedContainerURLForBaseAppBundleId:(NSString *)baseAppBundleId {
    NSString *group = [self appGroupIdentifierForBaseAppBundleId:baseAppBundleId];
    NSURL *url = [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:group];
    if (HorizonConfiguredGroup() && url) {
        // Fail closed until the main app has committed a writable, shared storage choice.
        NSURL *marker = [url URLByAppendingPathComponent:@"horizon-sharing-v1.txt"];
        NSString *token = [NSString stringWithContentsOfURL:marker encoding:NSUTF8StringEncoding error:NULL];
        if (![token isEqualToString:HorizonSharingToken(group, baseAppBundleId)]) {
            return nil;
        }
    }
    return url;
}

+ (BOOL)horizonUsesPrivateStorage {
    return HorizonConfiguredGroup() && [HorizonPin() isEqualToString:@"private-v1"];
}

+ (void)recordStartupPhase:(HorizonStartupPhase)phase {
    if (!HorizonConfiguredGroup() || phase < HorizonStartupPhaseLaunch || phase > HorizonStartupPhaseFilesystemError) {
        return;
    }
    @synchronized(self) {
        NSURL *documents = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
        NSURL *directory = [documents URLByAppendingPathComponent:@"StartupDiagnostics" isDirectory:YES];
        if (!directory || ![NSFileManager.defaultManager createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:NULL]) {
            return;
        }
        NSURL *current = [directory URLByAppendingPathComponent:@"startup.log"];
        NSURL *previous = [directory URLByAppendingPathComponent:@"startup.previous.log"];
        NSData *existing = [NSData dataWithContentsOfURL:current];
        // At most two 32 KiB files. Only these diagnostic files are ever rotated.
        if (existing.length > 32000 || phase == HorizonStartupPhaseLaunch) {
            if (existing.length) {
                [existing writeToURL:previous options:NSDataWritingAtomic error:NULL];
            }
            existing = nil;
        }
        NSMutableData *data = existing ? [existing mutableCopy] : [NSMutableData data];
        NSString *line = [NSString stringWithFormat:@"v1 phase=%ld\n", (long)phase];
        [data appendData:[line dataUsingEncoding:NSUTF8StringEncoding]];
        [data writeToURL:current options:NSDataWritingAtomic error:NULL];
        [directory setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:NULL];
    }
}

+ (NSURL *)startupContainerURLForBaseAppBundleId:(NSString *)baseAppBundleId {
    NSString *group = [self appGroupIdentifierForBaseAppBundleId:baseAppBundleId];
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *shared = [fm containerURLForSecurityApplicationGroupIdentifier:group];
    if (!HorizonConfiguredGroup()) {
        return shared; // Official/non-opt-in behavior remains unchanged.
    }
    [self recordStartupPhase:shared ? HorizonStartupPhaseGroupAvailable : HorizonStartupPhaseGroupUnavailable];
    if (shared) {
        // Only this app's activation marker; never a database or account file.
        [fm removeItemAtURL:[shared URLByAppendingPathComponent:@"horizon-sharing-v1.txt"] error:NULL];
    }
    NSURL *policy = HorizonPolicyDirectory();
    if (!policy || ![fm createDirectoryAtURL:policy withIntermediateDirectories:YES attributes:nil error:NULL]) {
        [self recordStartupPhase:HorizonStartupPhaseFilesystemError];
        return nil;
    }
    BOOL pinExists = [fm fileExistsAtPath:HorizonPinURL().path];
    NSString *pin = HorizonPin();
    NSString *sharedPin = [@"group-v1:" stringByAppendingString:group];
    if (!pinExists) {
        NSString *legacyGroup = [@"group." stringByAppendingString:baseAppBundleId];
        if (![legacyGroup isEqualToString:group]) {
            NSURL *legacy = [fm containerURLForSecurityApplicationGroupIdentifier:legacyGroup];
            if (legacy && [fm fileExistsAtPath:[legacy URLByAppendingPathComponent:@"telegram-data"].path]) {
                // Existing legacy storage requires an explicit migration plan, never a silent switch.
                [self recordStartupPhase:HorizonStartupPhaseConfigurationFailed];
                return nil;
            }
        }
        NSURL *privateRoot = [[policy URLByAppendingPathComponent:@"PrivateData"] URLByAppendingPathComponent:@"telegram-data"];
        if ([fm fileExistsAtPath:privateRoot.path]) {
            pin = @"private-v1";
        }
    }
    int pinState = [pin isEqualToString:@"private-v1"] ? 2 : (!pinExists ? 0 : ([pin isEqualToString:sharedPin] ? 1 : 3));
    HorizonStorageDecision decision = HorizonSelectStorage(pinState, shared != nil);
    // A missing previously selected group is an error, NOT a new empty account store.
    if (decision == HorizonStorageStop) {
        [self recordStartupPhase:HorizonStartupPhaseStorageUnavailable];
        return nil;
    }
    BOOL usePrivate = decision == HorizonStoragePrivate;
    NSURL *selected = usePrivate ? [policy URLByAppendingPathComponent:@"PrivateData" isDirectory:YES] : shared;
    // Never change location once pinned, even if a later signature grants a group.
    if (!selected) {
        [self recordStartupPhase:HorizonStartupPhaseStorageUnavailable];
        return nil;
    }
    NSURL *root = [selected URLByAppendingPathComponent:@"telegram-data" isDirectory:YES];
    [self recordStartupPhase:HorizonStartupPhaseWriteTestBegin];
    if (![fm createDirectoryAtURL:root withIntermediateDirectories:YES attributes:nil error:NULL]) {
        [self recordStartupPhase:HorizonStartupPhaseWriteTestFailed];
        return nil;
    }
    NSURL *probe = [root URLByAppendingPathComponent:[@"horizon-write-probe-" stringByAppendingString:NSUUID.UUID.UUIDString]];
    NSData *buffer = [NSMutableData dataWithLength:1024 * 1024];
    BOOL writable = [buffer writeToURL:probe options:NSDataWritingAtomic error:NULL];
    // Remove only the random probe this launch just created; never touch user data.
    [fm removeItemAtURL:probe error:NULL];
    if (!writable) {
        [self recordStartupPhase:HorizonStartupPhaseWriteTestFailed];
        return nil;
    }
    [self recordStartupPhase:HorizonStartupPhaseWriteTestPassed];
    NSString *selection = usePrivate ? @"private-v1" : sharedPin;
    if (!pinExists && ![selection writeToURL:HorizonPinURL() atomically:YES encoding:NSUTF8StringEncoding error:NULL]) {
        [self recordStartupPhase:HorizonStartupPhaseFilesystemError];
        return nil;
    }
    [self recordStartupPhase:usePrivate ? HorizonStartupPhasePrivateStorage : HorizonStartupPhaseStoragePinned];
    return selected;
}

+ (BOOL)activateSharedStorageForBaseAppBundleId:(NSString *)baseAppBundleId {
    if (!HorizonConfiguredGroup() || [self horizonUsesPrivateStorage]) {
        return YES;
    }
    NSString *group = [self appGroupIdentifierForBaseAppBundleId:baseAppBundleId];
    NSURL *shared = [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:group];
    if (!shared) {
        return NO;
    }
    NSURL *marker = [shared URLByAppendingPathComponent:@"horizon-sharing-v1.txt"];
    BOOL activated = [HorizonSharingToken(group, baseAppBundleId) writeToURL:marker atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    if (!activated) {
        [self recordStartupPhase:HorizonStartupPhaseFilesystemError];
    }
    return activated;
}
@end
