#include <assert.h>
#include <stdio.h>
#include "../../submodules/BuildConfig/PublicHeaders/BuildConfig/HorizonStoragePolicy.h"
int main(void) {
    assert(HorizonSelectStorage(0, 1) == HorizonStorageShared);
    assert(HorizonSelectStorage(0, 0) == HorizonStoragePrivate);
    assert(HorizonSelectStorage(1, 1) == HorizonStorageShared);
    assert(HorizonSelectStorage(1, 0) == HorizonStorageStop);
    assert(HorizonSelectStorage(2, 1) == HorizonStoragePrivate);
    assert(HorizonSelectStorage(2, 0) == HorizonStoragePrivate);
    assert(HorizonSelectStorage(3, 1) == HorizonStorageStop);
    assert(HorizonSelectStorage(3, 0) == HorizonStorageStop);
    puts("PASS: all 8 production storage-policy cases");
    return 0;
}
