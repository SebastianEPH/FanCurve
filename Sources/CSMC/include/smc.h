// Minimal access to the Apple System Management Controller (SMC) via IOKit.
// Reading works as a normal user; writing (fan control) requires root.
#ifndef FANCURVE_SMC_H
#define FANCURVE_SMC_H

#include <stdint.h>
#include <stdbool.h>
#include <IOKit/IOKitLib.h>

typedef struct {
    uint32_t key;        // four-char code, e.g. 'F0Ac'
    uint32_t dataType;   // four-char code, e.g. 'flt ', 'ui8 '
    uint32_t dataSize;
    uint8_t  bytes[32];
} SMCValue;

// Opens a connection to AppleSMC. Returns KERN_SUCCESS on success.
kern_return_t smc_open(io_connect_t *conn);
void smc_close(io_connect_t conn);

// Reads a key. On success fills `out` (dataSize 0 means the key does not exist).
kern_return_t smc_read(io_connect_t conn, uint32_t key, SMCValue *out);

// Writes raw bytes to a key. `size` must match the key's dataSize.
kern_return_t smc_write(io_connect_t conn, uint32_t key, const uint8_t *bytes, uint32_t size);

// Number of keys exposed by the SMC (value of '#KEY').
uint32_t smc_key_count(io_connect_t conn);

// Key at the given index (for enumeration). Returns 0 on failure.
uint32_t smc_key_at_index(io_connect_t conn, uint32_t index);

// Type/size of a key without reading its value.
kern_return_t smc_key_info(io_connect_t conn, uint32_t key, uint32_t *dataType, uint32_t *dataSize);

#endif
