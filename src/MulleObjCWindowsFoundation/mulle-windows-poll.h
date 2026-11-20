//
//  mulle-windows-poll.h
//  MulleObjCOSFoundation
//
//  Copyright (c) 2026 Nat! - Mulle kybernetiK.
//  All rights reserved.
//
//
//  Redistribution and use in source and binary forms, with or without
//  modification, are permitted provided that the following conditions are met:
//
//  Redistributions of source code must retain the above copyright notice, this
//  list of conditions and the following disclaimer.
//
//  Redistributions in binary form must reproduce the above copyright notice,
//  this list of conditions and the following disclaimer in the documentation
//  and/or other materials provided with the distribution.
//
//  Neither the name of Mulle kybernetiK nor the names of its contributors
//  may be used to endorse or promote products derived from this software
//  without specific prior written permission.
//
//  THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS"
//  AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
//  IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
//  ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE
//  LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
//  CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
//  SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
//  INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
//  CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
//  ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
//  POSSIBILITY OF SUCH DAMAGE.
//
#ifndef mulle_windows_poll_h__
#define mulle_windows_poll_h__

#include <stdint.h>

#include "include.h"


//
// Readiness flags. The values are the POSIX poll(2) ones, so a struct that
// mirrored pollfd keeps working unchanged when it switches to this call.
//
#define MULLE_WINDOWS_POLLIN     0x0001
#define MULLE_WINDOWS_POLLOUT    0x0004
#define MULLE_WINDOWS_POLLERR    0x0008
#define MULLE_WINDOWS_POLLHUP    0x0010
#define MULLE_WINDOWS_POLLNVAL   0x0020


//
// How long one wait slice is. Windows cannot wait on sockets, pipes and
// consoles with a single call, so the wait is repeated in slices of this
// length. Sockets are checked with WSAPoll(0), pipes with PeekNamedPipe and
// consoles by their signaled state, all of which are non-blocking.
//
// The effective latency is at least the system timer granularity (normally
// 15.6ms) unless something raised it with timeBeginPeriod.
//
#define MULLE_WINDOWS_POLL_LATENCY_MS   8


//
// One descriptor to wait on. `handle` is a Win32 HANDLE (file, pipe, console,
// or socket) -- the same value NSFileHandle( Windows) keeps in its _fd slot,
// not a CRT file descriptor. `revents` is filled in by the call.
//
struct mulle_windows_pollfd
{
   intptr_t   handle;
   short      events;
   short      revents;
};


//
// Wait until at least one descriptor is ready or `timeout_ms` passes.
// A negative timeout waits until something is ready.
//
// Returns the number of descriptors with a non-zero revents, 0 on timeout
// and -1 if the descriptors could not be polled at all.
//
// Known limitation: write readiness of a pipe is not detectable on Windows
// and is never reported, so a poll that only asks for MULLE_WINDOWS_POLLOUT
// on a pipe will time out.
//
MULLE_OBJC_WINDOWS_FOUNDATION_GLOBAL
int   mulle_windows_poll( struct mulle_windows_pollfd *fds,
                          unsigned int nfds,
                          int timeout_ms);

#endif
