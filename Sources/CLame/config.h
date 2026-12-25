/* The configuration of the CLame target for macOS 14 and later, arm64 and x86_64. */
#ifndef LAME_CONFIG_H
#define LAME_CONFIG_H
#define STDC_HEADERS 1
#define HAVE_ERRNO_H 1
#define HAVE_FCNTL_H 1
#define HAVE_STDINT_H 1
#define HAVE_INTTYPES_H 1
/* No TAKEHIRO_IEEE754_HACK: LAME tests it with #ifdef, so any definition turns it on.
   LAME 3.101 turned it off by default: on current CPUs it is slower. */
#define USE_FAST_LOG 1
typedef float ieee754_float32_t;
#endif
