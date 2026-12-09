#include "smc.h"
#include <string.h>

// Layout of the structure AppleSMC expects (must be exactly 80 bytes).
typedef struct {
    char major;
    char minor;
    char build;
    char reserved[1];
    uint16_t release;
} SMCKeyData_vers_t;

typedef struct {
    uint16_t version;
    uint16_t length;
    uint32_t cpuPLimit;
    uint32_t gpuPLimit;
    uint32_t memPLimit;
} SMCKeyData_pLimitData_t;

typedef struct {
    uint32_t dataSize;
    uint32_t dataType;
    uint8_t  dataAttributes;
} SMCKeyData_keyInfo_t;

typedef struct {
    uint32_t key;
    SMCKeyData_vers_t vers;
    SMCKeyData_pLimitData_t pLimitData;
    SMCKeyData_keyInfo_t keyInfo;
    uint8_t  result;
    uint8_t  status;
    uint8_t  data8;
    uint32_t data32;
    uint8_t  bytes[32];
} SMCKeyData_t;

_Static_assert(sizeof(SMCKeyData_t) == 80, "SMCKeyData_t must be 80 bytes");

enum {
    kSMCHandleYPCEvent  = 2,
    kSMCReadKey         = 5,
    kSMCWriteKey        = 6,
    kSMCGetKeyFromIndex = 8,
    kSMCGetKeyInfo      = 9,
};

static kern_return_t smc_call(io_connect_t conn, SMCKeyData_t *in, SMCKeyData_t *out) {
    size_t outSize = sizeof(SMCKeyData_t);
    kern_return_t kr = IOConnectCallStructMethod(conn, kSMCHandleYPCEvent,
                                                 in, sizeof(SMCKeyData_t), out, &outSize);
    if (kr != KERN_SUCCESS) return kr;
    // result != 0 means the SMC rejected the request (e.g. key not found = 0x84).
    return out->result == 0 ? KERN_SUCCESS : (kern_return_t)(0x10000 | out->result);
}

kern_return_t smc_open(io_connect_t *conn) {
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (!service) return kIOReturnNotFound;
    kern_return_t kr = IOServiceOpen(service, mach_task_self(), 0, conn);
    IOObjectRelease(service);
    return kr;
}

void smc_close(io_connect_t conn) {
    IOServiceClose(conn);
}

kern_return_t smc_key_info(io_connect_t conn, uint32_t key, uint32_t *dataType, uint32_t *dataSize) {
    SMCKeyData_t in, out;
    memset(&in, 0, sizeof in);
    memset(&out, 0, sizeof out);
    in.key = key;
    in.data8 = kSMCGetKeyInfo;
    kern_return_t kr = smc_call(conn, &in, &out);
    if (kr != KERN_SUCCESS) return kr;
    if (dataType) *dataType = out.keyInfo.dataType;
    if (dataSize) *dataSize = out.keyInfo.dataSize;
    return KERN_SUCCESS;
}

kern_return_t smc_read(io_connect_t conn, uint32_t key, SMCValue *value) {
    memset(value, 0, sizeof *value);
    value->key = key;

    uint32_t type = 0, size = 0;
    kern_return_t kr = smc_key_info(conn, key, &type, &size);
    if (kr != KERN_SUCCESS) return kr;
    if (size > sizeof value->bytes) return kIOReturnBadArgument;

    SMCKeyData_t in, out;
    memset(&in, 0, sizeof in);
    memset(&out, 0, sizeof out);
    in.key = key;
    in.keyInfo.dataSize = size;
    in.data8 = kSMCReadKey;
    kr = smc_call(conn, &in, &out);
    if (kr != KERN_SUCCESS) return kr;

    value->dataType = type;
    value->dataSize = size;
    memcpy(value->bytes, out.bytes, size);
    return KERN_SUCCESS;
}

kern_return_t smc_write(io_connect_t conn, uint32_t key, const uint8_t *bytes, uint32_t size) {
    uint32_t type = 0, realSize = 0;
    kern_return_t kr = smc_key_info(conn, key, &type, &realSize);
    if (kr != KERN_SUCCESS) return kr;
    if (realSize != size || size > 32) return kIOReturnBadArgument;

    SMCKeyData_t in, out;
    memset(&in, 0, sizeof in);
    memset(&out, 0, sizeof out);
    in.key = key;
    in.data8 = kSMCWriteKey;
    in.keyInfo.dataSize = size;
    memcpy(in.bytes, bytes, size);
    return smc_call(conn, &in, &out);
}

uint32_t smc_key_count(io_connect_t conn) {
    SMCValue v;
    if (smc_read(conn, 0x234B4559 /* '#KEY' */, &v) != KERN_SUCCESS || v.dataSize < 4) return 0;
    return ((uint32_t)v.bytes[0] << 24) | ((uint32_t)v.bytes[1] << 16) |
           ((uint32_t)v.bytes[2] << 8)  |  (uint32_t)v.bytes[3];
}

uint32_t smc_key_at_index(io_connect_t conn, uint32_t index) {
    SMCKeyData_t in, out;
    memset(&in, 0, sizeof in);
    memset(&out, 0, sizeof out);
    in.data8 = kSMCGetKeyFromIndex;
    in.data32 = index;
    if (smc_call(conn, &in, &out) != KERN_SUCCESS) return 0;
    return out.key;
}
