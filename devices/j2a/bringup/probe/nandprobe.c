// nandprobe: read-only IORegistry dump of the NAND stack on a 32-bit iOS 9 device.
// 1. IODeviceTree:/arm-io/flash-controller0 and its children, with every property (the live
//    values iBoot fills in: #ce, blocks-cau, #page-bytes, ppn-features, device-readid, ...).
// 2. Every IOService-plane entry whose class or name looks like part of the flash stack, with
//    its properties. It opens no user client and does no I/O to the flash.
#include <CoreFoundation/CoreFoundation.h>
#include <mach/mach.h>
#include <regex.h>
#include <stdio.h>
#include <string.h>

typedef mach_port_t io_object_t, io_registry_entry_t, io_iterator_t;
typedef char io_name_t[128];
extern const mach_port_t kIOMasterPortDefault;
io_registry_entry_t IORegistryEntryFromPath(mach_port_t, const char *);
kern_return_t IORegistryEntryCreateCFProperties(io_registry_entry_t, CFMutableDictionaryRef *, CFAllocatorRef, uint32_t);
kern_return_t IORegistryEntryGetChildIterator(io_registry_entry_t, const char *, io_iterator_t *);
kern_return_t IORegistryCreateIterator(mach_port_t, const char *, uint32_t, io_iterator_t *);
kern_return_t IORegistryEntryGetName(io_registry_entry_t, char *);
kern_return_t IORegistryEntryGetPath(io_registry_entry_t, const char *, char *);
kern_return_t IOObjectGetClass(io_object_t, char *);
io_object_t IOIteratorNext(io_iterator_t);
kern_return_t IOObjectRelease(io_object_t);
#define kIORegistryIterateRecursively 1

static void print_value(CFTypeRef v, int indent);

static void print_data(CFDataRef d) {
    CFIndex n = CFDataGetLength(d);
    const uint8_t *b = CFDataGetBytePtr(d);
    int printable = n > 0;
    for (CFIndex i = 0; i < n; i++)
        if (!(b[i] == 0 || (b[i] >= 32 && b[i] < 127))) { printable = 0; break; }
    if (printable && b[0] != 0) {
        printf("\"");
        for (CFIndex i = 0; i < n; i++) putchar(b[i] ? b[i] : '|');
        printf("\"");
    } else if (n % 4 == 0 && n <= 64) {
        printf("<");
        for (CFIndex i = 0; i < n; i += 4) {
            uint32_t w; memcpy(&w, b + i, 4);
            printf("%s0x%x", i ? " " : "", w);
        }
        printf(">");
    }
    printf(" [%ld bytes:", (long)n);
    for (CFIndex i = 0; i < n && i < 512; i++) printf(" %02x", b[i]);
    printf("%s]", n > 512 ? " ..." : "");
}

static void print_dict(CFDictionaryRef d, int indent) {
    CFIndex n = CFDictionaryGetCount(d);
    const void **keys = calloc(n, sizeof(void *)), **vals = calloc(n, sizeof(void *));
    CFDictionaryGetKeysAndValues(d, keys, vals);
    for (CFIndex i = 0; i < n; i++) {
        char k[256]; k[0] = 0x3f; k[1] = 0;
        if (CFGetTypeID(keys[i]) == CFStringGetTypeID())
            CFStringGetCString(keys[i], k, sizeof k, kCFStringEncodingUTF8);
        printf("%*s%s = ", indent, "", k);
        print_value(vals[i], indent + 2);
        printf("\n");
    }
    free(keys); free(vals);
}

static void print_value(CFTypeRef v, int indent) {
    CFTypeID t = CFGetTypeID(v);
    if (t == CFDataGetTypeID()) print_data(v);
    else if (t == CFStringGetTypeID()) {
        char s[1024]; CFStringGetCString(v, s, sizeof s, kCFStringEncodingUTF8); printf("\"%s\"", s);
    } else if (t == CFNumberGetTypeID()) {
        long long x = 0; CFNumberGetValue(v, kCFNumberLongLongType, &x); printf("%lld (0x%llx)", x, x);
    } else if (t == CFBooleanGetTypeID()) printf("%s", CFBooleanGetValue(v) ? "true" : "false");
    else if (t == CFDictionaryGetTypeID()) { printf("{\n"); print_dict(v, indent); printf("%*s}", indent - 2, ""); }
    else if (t == CFArrayGetTypeID()) {
        printf("(");
        for (CFIndex i = 0; i < CFArrayGetCount(v); i++) { if (i) printf(", "); print_value(CFArrayGetValueAtIndex(v, i), indent); }
        printf(")");
    } else printf("<type %lu>", (unsigned long)t);
}

static void dump_entry(io_registry_entry_t e, const char *plane, int depth) {
    io_name_t name, cls; name[0] = cls[0] = 0;
    char path[512]; path[0] = 0;
    IORegistryEntryGetName(e, name);
    IOObjectGetClass(e, cls);
    IORegistryEntryGetPath(e, plane, path);
    printf("\n=== %s  [class %s]\n    %s\n", name, cls, path);
    CFMutableDictionaryRef props = NULL;
    if (IORegistryEntryCreateCFProperties(e, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS && props) {
        print_dict(props, 4);
        CFRelease(props);
    }
    if (depth < 0) return;
    io_iterator_t it;
    if (IORegistryEntryGetChildIterator(e, plane, &it) == KERN_SUCCESS) {
        io_object_t c;
        while ((c = IOIteratorNext(it))) { dump_entry(c, plane, depth + 1); IOObjectRelease(c); }
        IOObjectRelease(it);
    }
}

int main(void) {
    setvbuf(stdout, NULL, _IOFBF, 1 << 16);
    printf("##### IODeviceTree flash-controller0 subtree\n");
    io_registry_entry_t fc = IORegistryEntryFromPath(kIOMasterPortDefault, "IODeviceTree:/arm-io/flash-controller0");
    if (fc) { dump_entry(fc, "IODeviceTree", 0); IOObjectRelease(fc); }
    else printf("not found\n");

    printf("\n##### IOService entries matching the flash stack\n");
    regex_t re;
    regcomp(&re, "nand|flash|ftl|ppn|fmi|vfl|lwvm|ioblockstorage|mediabsd|IOMedia", REG_EXTENDED | REG_ICASE | REG_NOSUB);
    io_iterator_t it;
    if (IORegistryCreateIterator(kIOMasterPortDefault, "IOService", kIORegistryIterateRecursively, &it) == KERN_SUCCESS) {
        io_object_t e;
        while ((e = IOIteratorNext(it))) {
            io_name_t name, cls; name[0] = cls[0] = 0;
            IORegistryEntryGetName(e, name);
            IOObjectGetClass(e, cls);
            if (!regexec(&re, cls, 0, NULL, 0) || !regexec(&re, name, 0, NULL, 0))
                dump_entry(e, "IOService", -1);
            IOObjectRelease(e);
        }
        IOObjectRelease(it);
    }
    return 0;
}
