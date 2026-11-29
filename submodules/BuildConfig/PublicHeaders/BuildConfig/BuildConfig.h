#import <Foundation/Foundation.h>

@interface DeviceSpecificEncryptionParameters : NSObject

@property (nonatomic, strong) NSData * _Nonnull key;
@property (nonatomic, strong) NSData * _Nonnull salt;

@end

// A closed phase vocabulary: startup diagnostics never accept arbitrary text or errors.
typedef NS_ENUM(NSInteger, HorizonStartupPhase) {
    HorizonStartupPhaseLaunch = 1,
    HorizonStartupPhaseGroupAvailable = 2,
    HorizonStartupPhaseGroupUnavailable = 3,
    HorizonStartupPhasePrivateStorage = 4,
    HorizonStartupPhaseStoragePinned = 5,
    HorizonStartupPhaseStorageUnavailable = 6,
    HorizonStartupPhaseWriteTestBegin = 7,
    HorizonStartupPhaseWriteTestPassed = 8,
    HorizonStartupPhaseWriteTestFailed = 9,
    HorizonStartupPhaseLoggerReady = 10,
    HorizonStartupPhaseWindowAttached = 11,
    HorizonStartupPhaseTerminating = 12,
    HorizonStartupPhaseConfigurationFailed = 13,
    HorizonStartupPhaseFilesystemError = 14
};

@interface BuildConfig : NSObject


- (instancetype _Nonnull)initWithBaseAppBundleId:(NSString * _Nonnull)baseAppBundleId;

@property (nonatomic, readonly) int32_t apiId;
@property (nonatomic, strong, readonly) NSString * _Nonnull apiHash;
@property (nonatomic, readonly) bool isInternalBuild;
@property (nonatomic, readonly) bool isAppStoreBuild;
@property (nonatomic, readonly) int64_t appStoreId;
@property (nonatomic, strong, readonly) NSString * _Nonnull appSpecificUrlScheme;
@property (nonatomic, readonly) bool isICloudEnabled;
@property (nonatomic, readonly) bool isSiriEnabled;

+ (NSString * _Nullable)keychainAccessGroupForBaseAppBundleId:(NSString * _Nonnull)baseAppBundleId NS_SWIFT_NAME(keychainAccessGroup(baseAppBundleId:));

+ (DeviceSpecificEncryptionParameters * _Nonnull)deviceSpecificEncryptionParameters:(NSString * _Nonnull)rootPath baseAppBundleId:(NSString * _Nonnull)baseAppBundleId;
- (NSData * _Nullable)bundleDataWithAppToken:(NSData * _Nullable)appToken tokenType:(NSString * _Nullable)tokenType tokenEnvironment:(NSString * _Nullable)tokenEnvironment signatureDict:(NSDictionary * _Nullable)signatureDict;

+ (void)getHardwareEncryptionAvailableWithBaseAppBundleId:(NSString * _Nonnull)baseAppBundleId completion:(void (^ _Nonnull)(NSData * _Nullable))completion;
+ (void)encryptApplicationSecret:(NSData * _Nonnull)secret baseAppBundleId:(NSString * _Nonnull)baseAppBundleId completion:(void (^ _Nonnull)(NSData * _Nullable, NSData * _Nullable))completion;
+ (void)decryptApplicationSecret:(NSData * _Nonnull)secret publicKey:(NSData * _Nonnull)publicKey baseAppBundleId:(NSString * _Nonnull)baseAppBundleId completion:(void (^ _Nonnull)(NSData * _Nullable, bool))completion;

@end

@interface BuildConfig (HorizonStartup)
+ (NSString * _Nonnull)appGroupIdentifierForBaseAppBundleId:(NSString * _Nonnull)baseAppBundleId NS_SWIFT_NAME(appGroupIdentifier(baseAppBundleId:));
// Extensions MUST use this accessor; it never creates an extension-private database.
+ (NSURL * _Nullable)sharedContainerURLForBaseAppBundleId:(NSString * _Nonnull)baseAppBundleId NS_SWIFT_NAME(sharedContainerURL(baseAppBundleId:));
+ (NSURL * _Nullable)startupContainerURLForBaseAppBundleId:(NSString * _Nonnull)baseAppBundleId NS_SWIFT_NAME(startupContainerURL(baseAppBundleId:));
+ (BOOL)horizonUsesPrivateStorage;
+ (BOOL)activateSharedStorageForBaseAppBundleId:(NSString * _Nonnull)baseAppBundleId NS_SWIFT_NAME(activateSharedStorage(baseAppBundleId:));
+ (void)recordStartupPhase:(HorizonStartupPhase)phase NS_SWIFT_NAME(recordStartupPhase(_:));
@end
