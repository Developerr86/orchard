// rawprop: write one IORegistry property's raw bytes to stdout. Read-only.
//   rawprop IODeviceTree:/arm-io/spi1/multi-touch multi-touch-calibration > mtcal.bin
//   rawprop class:AppleMultitouchN1SPI "Calibration Data" > mtcal.bin
#include <CoreFoundation/CoreFoundation.h>
#include <mach/mach.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

typedef mach_port_t io_object_t;
extern const mach_port_t kIOMasterPortDefault;
io_object_t IORegistryEntryFromPath(mach_port_t, const char *);
CFMutableDictionaryRef IOServiceMatching(const char *);
io_object_t IOServiceGetMatchingService(mach_port_t, CFDictionaryRef);
CFTypeRef IORegistryEntryCreateCFProperty(io_object_t, CFStringRef, CFAllocatorRef, uint32_t);
kern_return_t IOObjectRelease(io_object_t);

int main(int argc, char **argv) {
    if (argc != 3) { fprintf(stderr, "usage: rawprop <plane:/path | class:Name> <key>\n"); return 2; }
    io_object_t e = (argv[1][0]==0x63 && argv[1][1]==0x6c && argv[1][2]==0x61 && argv[1][3]==0x73 && argv[1][4]==0x73 && argv[1][5]==0x3a)
        ? IOServiceGetMatchingService(kIOMasterPortDefault, IOServiceMatching(argv[1] + 6))
        : IORegistryEntryFromPath(kIOMasterPortDefault, argv[1]);
    if (!e) { fprintf(stderr, "no entry %s\n", argv[1]); return 1; }
    CFStringRef k = CFStringCreateWithCString(NULL, argv[2], kCFStringEncodingUTF8);
    CFTypeRef v = IORegistryEntryCreateCFProperty(e, k, kCFAllocatorDefault, 0);
    if (!v || CFGetTypeID(v) != CFDataGetTypeID()) { fprintf(stderr, "no data property %s\n", argv[2]); return 1; }
    CFIndex n = CFDataGetLength(v);
    write(1, CFDataGetBytePtr(v), (size_t)n);
    fprintf(stderr, "%ld bytes\n", (long)n);
    CFRelease(v); CFRelease(k); IOObjectRelease(e);
    return 0;
}
