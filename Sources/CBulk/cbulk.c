#include "cbulk.h"
#include <errno.h>
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <sys/attr.h>
#include <sys/resource.h>
#include <sys/vnode.h>
#include <unistd.h>

#define TAKE(dst) do { memcpy(&(dst), p, sizeof(dst)); p += sizeof(dst); } while (0)

int cb_never_download(void) {
    return setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS, IOPOL_MATERIALIZE_DATALESS_FILES_OFF);
}

int cb_leave_dates_alone(void) {
    return setiopolicy_np(IOPOL_TYPE_VFS_ATIME_UPDATES, IOPOL_SCOPE_PROCESS, IOPOL_ATIME_UPDATES_OFF);
}

int cb_list(const char *path, cb_visit visit, void *ctx) {
    int fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0) return errno;
    struct attrlist al;
    memset(&al, 0, sizeof al);
    al.bitmapcount = ATTR_BIT_MAP_COUNT;
    al.commonattr = ATTR_CMN_RETURNED_ATTRS | ATTR_CMN_NAME | ATTR_CMN_ERROR | ATTR_CMN_DEVID |
                    ATTR_CMN_OBJTYPE | ATTR_CMN_CRTIME | ATTR_CMN_MODTIME | ATTR_CMN_ACCTIME | ATTR_CMN_ACCESSMASK | ATTR_CMN_FLAGS | ATTR_CMN_FILEID;
    al.dirattr = ATTR_DIR_MOUNTSTATUS;
    al.fileattr = ATTR_FILE_LINKCOUNT | ATTR_FILE_ALLOCSIZE | ATTR_FILE_DATALENGTH;
    size_t cap = 256 * 1024;
    char *buf = malloc(cap);
    if (!buf) { close(fd); return ENOMEM; }
    int rc = 0;
    for (;;) {
        int n = getattrlistbulk(fd, &al, buf, cap, 0);
        if (n < 0) { if (errno == EINTR) continue; rc = errno; break; }
        if (n == 0) break;
        char *rec = buf;
        for (int i = 0; i < n; i++) {
            char *p = rec;
            uint32_t len; TAKE(len);
            attribute_set_t got; TAKE(got);
            uint32_t err = 0;
            cb_entry e; memset(&e, 0, sizeof e);
            // Attributes are packed in bit order, except ERROR, which follows RETURNED_ATTRS.
            if (got.commonattr & ATTR_CMN_ERROR) TAKE(err);
            if (got.commonattr & ATTR_CMN_NAME) {
                attrreference_t ref; char *base = p; TAKE(ref);
                e.name = base + ref.attr_dataoffset;
            }
            if (got.commonattr & ATTR_CMN_DEVID) { dev_t d; TAKE(d); e.dev = d; }
            if (got.commonattr & ATTR_CMN_OBJTYPE) { fsobj_type_t t; TAKE(t); e.objtype = t; }
            int64_t made = 0;
            if (got.commonattr & ATTR_CMN_CRTIME) { struct timespec ts; TAKE(ts); made = ts.tv_sec; }
            if (got.commonattr & ATTR_CMN_MODTIME) { struct timespec ts; TAKE(ts); e.mtime = e.seen = ts.tv_sec; }
            if (got.commonattr & ATTR_CMN_ACCTIME) { struct timespec ts; TAKE(ts); if (ts.tv_sec > e.seen) e.seen = ts.tv_sec; }
            if (e.objtype == VDIR) e.seen = made;   // looking into a folder counts as reading it, so only its making says something
            if (got.commonattr & ATTR_CMN_ACCESSMASK) TAKE(e.mode);
            if (got.commonattr & ATTR_CMN_FLAGS) TAKE(e.flags);
            if (got.commonattr & ATTR_CMN_FILEID) TAKE(e.fileid);
            if (got.dirattr & ATTR_DIR_MOUNTSTATUS) { uint32_t m; TAKE(m); e.mountpoint = (m & DIR_MNTSTATUS_MNTPOINT) != 0; }
            if (got.fileattr & ATTR_FILE_LINKCOUNT) TAKE(e.linkcount);
            if (got.fileattr & ATTR_FILE_ALLOCSIZE) TAKE(e.allocsize);
            if (got.fileattr & ATTR_FILE_DATALENGTH) TAKE(e.datalength);
            if (!err && e.name) visit(&e, ctx);
            rec += len;
        }
    }
    free(buf);
    close(fd);
    return rc;
}

static int ext_attr(const char *path, attrgroup_t which, void *out) {
    struct attrlist al;
    memset(&al, 0, sizeof al);
    al.bitmapcount = ATTR_BIT_MAP_COUNT;
    al.forkattr = which;
    struct { uint32_t len; uint64_t value; } __attribute__((packed, aligned(4))) r;
    memset(&r, 0, sizeof r);
    if (getattrlist(path, &al, &r, sizeof r, FSOPT_NOFOLLOW | FSOPT_ATTR_CMN_EXTENDED) != 0) return -1;
    if (r.len < sizeof r) return -1;
    memcpy(out, &r.value, 8);
    return 0;
}

int64_t cb_private_size(const char *path) {
    int64_t v = 0;
    return ext_attr(path, ATTR_CMNEXT_PRIVATESIZE, &v) == 0 ? v : -1;
}

uint64_t cb_clone_id(const char *path) {
    uint64_t v = 0;
    return ext_attr(path, ATTR_CMNEXT_CLONEID, &v) == 0 ? v : 0;
}
