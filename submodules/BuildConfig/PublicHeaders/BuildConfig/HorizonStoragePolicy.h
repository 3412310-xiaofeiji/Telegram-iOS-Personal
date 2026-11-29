#ifndef HORIZON_STORAGE_POLICY_H
#define HORIZON_STORAGE_POLICY_H
// Pure policy shared by production startup and host tests. No filesystem side effects.
typedef enum {
    HorizonStorageStop = 0,
    HorizonStorageShared = 1,
    HorizonStoragePrivate = 2
} HorizonStorageDecision;
// pin: 0 absent, 1 matching shared group, 2 private, 3 invalid/unreadable/mismatched.
static inline HorizonStorageDecision HorizonSelectStorage(int pin, int sharedAvailable) {
    if (pin == 3 || (pin == 1 && !sharedAvailable)) return HorizonStorageStop;
    if (pin == 2 || (pin == 0 && !sharedAvailable)) return HorizonStoragePrivate;
    return HorizonStorageShared;
}
#endif
