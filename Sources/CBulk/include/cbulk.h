#ifndef CBULK_H
#define CBULK_H
#include <stdint.h>
#include <sys/types.h>
#include "match.h"

typedef struct {
    const char *name;
    uint32_t objtype;     // VREG=1, VDIR=2, VLNK=5
    int32_t  dev;
    uint64_t fileid;
    int64_t  mtime;
    int64_t  seen;        // files: when last changed or read, as far as macOS wrote it down. Folders: when made
    uint32_t flags;       // st_flags
    uint32_t mode;        // permission bits
    uint32_t linkcount;
    int64_t  allocsize;
    int64_t  datalength;
    int32_t  mountpoint;  // nonzero when the directory is a mount point
} cb_entry;

typedef void (*cb_visit)(const cb_entry *entry, void *ctx);

/// Stops this process from ever pulling iCloud-only files or folders down to the disk just by looking at them.
int cb_never_download(void);
/// Stops macOS from noting this process's own reads as use of a file, so a scan never makes old things look recent.
int cb_leave_dates_alone(void);

/// Lists one directory with getattrlistbulk. Returns 0, or errno.
int cb_list(const char *path, cb_visit visit, void *ctx);

/// Bytes that belong to this file alone, i.e. what deleting it frees. -1 if unknown.
int64_t cb_private_size(const char *path);
/// APFS clone family id. 0 if unknown.
uint64_t cb_clone_id(const char *path);
#endif
