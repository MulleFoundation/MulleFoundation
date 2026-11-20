//
//  mulle-windows-poll.c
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

// import-private.h must come first: mulle-c11 redefines BOOL and has to be
// seen before <windows.h> does. winsock2.h then has to come before windows.h.
#include "import-private.h"

#ifndef WIN32_LEAN_AND_MEAN
# define WIN32_LEAN_AND_MEAN
#endif

#include <winsock2.h>
#include <windows.h>

#include <limits.h>
#include <stdlib.h>
#include <string.h>

#include "mulle-windows-poll.h"


//
// WSAStartup is needed before the first getsockopt/WSAPoll. It is done once,
// on first use, so a process that never waits on a socket does not pay for it.
//
static INIT_ONCE   _winsock_once = INIT_ONCE_STATIC_INIT;
static int         _winsock_ok;


// Return int, not BOOL: mulle-c11 redefines BOOL as an enum, which does not
// match the WINBOOL that PINIT_ONCE_FN demands.
static int CALLBACK   _init_winsock( PINIT_ONCE once, PVOID param, PVOID *context)
{
   WSADATA   data;

   (void) once;
   (void) param;
   (void) context;

   _winsock_ok = (WSAStartup( MAKEWORD( 2, 2), &data) == 0);
   return( 1);
}


static int   ensure_winsock( void)
{
   InitOnceExecuteOnce( &_winsock_once, _init_winsock, NULL, NULL);
   return( _winsock_ok);
}


static int   is_socket( intptr_t handle)
{
   int   type;
   int   len;

   if( ! ensure_winsock())
      return( 0);

   len = sizeof( type);
   return( getsockopt( (SOCKET) handle, SOL_SOCKET, SO_TYPE,
                       (char *) &type, &len) == 0);
}


static short   socket_events( short events)
{
   short   p;

   p = 0;
   if( events & MULLE_WINDOWS_POLLIN)
      p |= POLLRDNORM;
   if( events & MULLE_WINDOWS_POLLOUT)
      p |= POLLWRNORM;
   return( p);
}


static short   socket_revents( short revents)
{
   short   e;

   e = 0;
   if( revents & (POLLRDNORM|POLLIN))
      e |= MULLE_WINDOWS_POLLIN;
   if( revents & (POLLWRNORM|POLLOUT))
      e |= MULLE_WINDOWS_POLLOUT;
   if( revents & POLLERR)
      e |= MULLE_WINDOWS_POLLERR;
   if( revents & POLLHUP)
      e |= MULLE_WINDOWS_POLLHUP;
   if( revents & POLLNVAL)
      e |= MULLE_WINDOWS_POLLNVAL;
   return( e);
}


//
// PeekNamedPipe is the only non-blocking way to ask a pipe whether it has
// data. A broken pipe means the writer is gone: report it as readable, so
// the reader wakes up and sees EOF, just like POLLHUP|POLLIN on Unix.
//
static short   pipe_revents( HANDLE h)
{
   DWORD   available;
   DWORD   error;

   available = 0;
   if( PeekNamedPipe( h, NULL, 0, NULL, &available, NULL))
   {
      if( available)
         return( MULLE_WINDOWS_POLLIN);
      return( 0);
   }

   error = GetLastError();
   if( error == ERROR_BROKEN_PIPE ||
       error == ERROR_PIPE_NOT_CONNECTED ||
       error == ERROR_HANDLE_EOF)
      return( MULLE_WINDOWS_POLLIN | MULLE_WINDOWS_POLLHUP);

   return( 0);
}


//
// A console input handle is signaled while its input buffer is not empty.
// Console output essentially never blocks, so it reports writable at once.
//
static short   character_revents( HANDLE h, short events)
{
   short   revents;

   revents = 0;
   if( (events & MULLE_WINDOWS_POLLIN) &&
       WaitForSingleObject( h, 0) == WAIT_OBJECT_0)
      revents |= MULLE_WINDOWS_POLLIN;
   if( events & MULLE_WINDOWS_POLLOUT)
      revents |= MULLE_WINDOWS_POLLOUT;
   return( revents);
}


static short   handle_revents( intptr_t handle, short events)
{
   HANDLE   h;
   DWORD    type;

   h = (HANDLE) handle;
   if( ! h || h == INVALID_HANDLE_VALUE)
      return( MULLE_WINDOWS_POLLNVAL);

   // GetFileType may report FILE_TYPE_UNKNOWN for an invalid handle only
   // through GetLastError, so clear it first.
   SetLastError( 0);
   type = GetFileType( h);

   switch( type)
   {
   case FILE_TYPE_PIPE :
      return( pipe_revents( h));

   case FILE_TYPE_CHAR :
      return( character_revents( h, events));

   case FILE_TYPE_DISK :
      // regular files are always ready for both directions
      return( events & (MULLE_WINDOWS_POLLIN|MULLE_WINDOWS_POLLOUT));

   case FILE_TYPE_UNKNOWN :
   default :
      if( GetLastError() == ERROR_INVALID_HANDLE)
         return( MULLE_WINDOWS_POLLNVAL);
      return( events & (MULLE_WINDOWS_POLLIN|MULLE_WINDOWS_POLLOUT));
   }
}


//
// One non-blocking round over all descriptors. Returns the number of ready
// descriptors, or (unsigned int) -1 if they could not be polled.
//
static unsigned int   poll_once( struct mulle_windows_pollfd *fds,
                                 unsigned int nfds)
{
   int              stack_map[ 8];
   WSAPOLLFD        stack_sockets[ 8];
   int              *map;
   WSAPOLLFD        *sockets;
   unsigned int     i;
   unsigned int     n_sockets;
   unsigned int     ready;
   short            revents;
   int              rval;

   sockets = stack_sockets;
   map     = stack_map;
   if( nfds > 8)
   {
      sockets = malloc( nfds * sizeof( WSAPOLLFD));
      map     = malloc( nfds * sizeof( int));
      if( ! sockets || ! map)
      {
         if( sockets != stack_sockets)
            free( sockets);
         if( map != stack_map)
            free( map);
         return( (unsigned int) -1);
      }
   }

   ready     = 0;
   n_sockets = 0;
   for( i = 0; i < nfds; i++)
   {
      fds[ i].revents = 0;
      if( fds[ i].handle && is_socket( fds[ i].handle))
      {
         sockets[ n_sockets].fd      = (SOCKET) fds[ i].handle;
         sockets[ n_sockets].events  = socket_events( fds[ i].events);
         sockets[ n_sockets].revents = 0;
         map[ n_sockets]             = (int) i;
         ++n_sockets;
         continue;
      }

      revents         = handle_revents( fds[ i].handle, fds[ i].events);
      fds[ i].revents = revents;
      if( revents)
         ++ready;
   }

   if( n_sockets)
   {
      rval = WSAPoll( sockets, n_sockets, 0);
      if( rval > 0)
      {
         for( i = 0; i < n_sockets; i++)
         {
            if( ! sockets[ i].revents)
               continue;

            revents = socket_revents( sockets[ i].revents);
            if( ! revents)
               continue;
            fds[ map[ i]].revents |= revents;
            ++ready;
         }
      }
      else
      {
         if( rval < 0)
            ready = (unsigned int) -1;
      }
   }

   if( sockets != stack_sockets)
      free( sockets);
   if( map != stack_map)
      free( map);
   return( ready);
}


int   mulle_windows_poll( struct mulle_windows_pollfd *fds,
                          unsigned int nfds,
                          int timeout_ms)
{
   ULONGLONG   start;
   ULONGLONG   now;
   long long   remaining;
   unsigned int ready;

   if( ! fds || ! nfds)
   {
      if( timeout_ms > 0)
         Sleep( (DWORD) timeout_ms);
      return( 0);
   }

   if( ! timeout_ms)
      return( (int) poll_once( fds, nfds));

   start = GetTickCount64();
   for(;;)
   {
      ready = poll_once( fds, nfds);
      if( ready)
         return( (int) ready);

      if( timeout_ms > 0)
      {
         now       = GetTickCount64();
         remaining = (long long) timeout_ms - (long long) (now - start);
         if( remaining <= 0)
            return( 0);
         if( remaining < MULLE_WINDOWS_POLL_LATENCY_MS)
         {
            Sleep( (DWORD) remaining);
            continue;
         }
      }

      Sleep( MULLE_WINDOWS_POLL_LATENCY_MS);
   }
}
