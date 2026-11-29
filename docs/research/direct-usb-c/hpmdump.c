// Read-only dump of an Apple HPM (TI ACE) USB-C controller's registers. Never writes, never commands.
#include "AppleHPMLib.h"
#include <IOKit/IOKitLib.h>
#include <CoreFoundation/CoreFoundation.h>
#include <stdio.h>
#include <stdlib.h>
int main(int argc, char **argv) {
    int wantRid = argc > 1 ? atoi(argv[1]) : 2;
    int chip = argc > 2 ? (int)strtol(argv[2], 0, 0) : 0;
    io_iterator_t it;
    IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleHPM"), &it);
    io_service_t s; AppleHPMLib **dev = 0; IOCFPlugInInterface **plug = 0;
    while ((s = IOIteratorNext(it))) {
        CFNumberRef n = IORegistryEntryCreateCFProperty(s, CFSTR("RID"), 0, 0); int rid = -1;
        if (n) { CFNumberGetValue(n, kCFNumberSInt32Type, &rid); CFRelease(n); }
        io_name_t cls; IOObjectGetClass(s, cls);
        fprintf(stderr, "service %s RID %d\n", cls, rid);
        if (rid != wantRid || dev) { IOObjectRelease(s); continue; }
        SInt32 score;
        kern_return_t r = IOCreatePlugInInterfaceForService(s, kAppleHPMLibType, kIOCFPlugInInterfaceID, &plug, &score);
        if (r) { fprintf(stderr, "plugin failed: 0x%x\n", r); return 1; }
        if ((*plug)->QueryInterface(plug, CFUUIDGetUUIDBytes(kAppleHPMLibInterface), (LPVOID *)&dev)) { fprintf(stderr, "QueryInterface failed\n"); return 1; }
        IOObjectRelease(s);
    }
    if (!dev) { fprintf(stderr, "no device with RID %d\n", wantRid); return 1; }
    for (int reg = 0; reg < 0x80; reg++) {
        unsigned char b[64] = {0}; uint64_t len = 0;
        IOReturn r = (*dev)->Read(dev, chip, reg, b, 64, 0, &len);
        if (r) { printf("%02x: err 0x%x\n", reg, r); continue; }
        int last = (int)len; while (last > 0 && !b[last - 1]) last--;
        if (!last) continue;
        printf("%02x [%2llu]:", reg, len);
        for (int i = 0; i < last; i++) printf(" %02x", b[i]);
        printf("   |");
        for (int i = 0; i < last; i++) putchar(b[i] >= 32 && b[i] < 127 ? b[i] : '.');
        printf("|\n");
    }
    IODestroyPlugInInterface(plug);
    return 0;
}
