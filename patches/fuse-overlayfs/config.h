/* config.h for building fuse-overlayfs without autotools (glibc, libfuse 3.10 or newer). */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE 1
#endif
#define _FILE_OFFSET_BITS 64
#define PACKAGE_VERSION "1.14-simyard"
#define PACKAGE_STRING "fuse-overlayfs 1.14-simyard"
#define USE_DIFF_HASH 1
#define HAVE_FUSE 1
#define HAVE_FUSE_CACHE_READDIR 1
#define HAVE_FUSE_COPY_FILE_RANGE 1
#define HAVE_COPY_FILE_RANGE 1
#define HAVE_OPEN_BY_HANDLE_AT 1
#define HAVE_SYS_SENDFILE_H 1
#define HAVE_STATX 1
#define HAVE_ERROR_H 1
/* gnulib's attribute and inline macros, as its configure would define them for GCC and Clang */
#define _GL_ATTRIBUTE_CONST __attribute__ ((__const__))
#define _GL_ATTRIBUTE_PURE __attribute__ ((__pure__))
#define _GL_ATTRIBUTE_MALLOC __attribute__ ((__malloc__))
#define _GL_ATTRIBUTE_NODISCARD __attribute__ ((__warn_unused_result__))
#define _GL_ATTRIBUTE_WUR __attribute__ ((__warn_unused_result__))
#define _GL_ATTRIBUTE_RETURNS_NONNULL __attribute__ ((__returns_nonnull__))
#define _GL_ATTRIBUTE_DEALLOC(f, i)
#define _GL_ATTRIBUTE_DEALLOC_FREE
#define _GL_INLINE_HEADER_BEGIN
#define _GL_INLINE_HEADER_END
#define _GL_INLINE static inline
#define _GL_EXTERN_INLINE static inline
