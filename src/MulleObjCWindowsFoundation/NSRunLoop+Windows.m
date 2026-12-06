/*
 *  MulleFoundation - the mulle-objc class library
 *
 *  NSRunLoop+Windows.m is a part of MulleObjCOSFoundation
 *
 *  Copyright (C) 2024 Mulle kybernetiK.
 *
 *  Redistribution and use in source and binary forms, with or without
 *  modification, are permitted provided that the following conditions are met:
 *
 *  Redistributions of source code must retain the above copyright notice, this
 *  list of conditions and the following disclaimer.
 *
 *  Redistributions in binary form must reproduce the above copyright notice,
 *  this list of conditions and the following disclaimer in the documentation
 *  and/or other materials provided with the distribution.
 *
 *  Neither the name of Mulle kybernetiK nor the names of its contributors
 *  may be used to endorse or promote products derived from this software
 *  without specific prior written permission.
 *
 *  THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS"
 *  AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 *  IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
 *  ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE
 *  LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
 *  CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
 *  SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
 *  INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
 *  CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
 *  ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
 *  POSSIBILITY OF SUCH DAMAGE.
 *  All rights reserved.
 *
 */

#import "import-private.h"

// other files in this library
#import <MulleObjCOSBaseFoundation/NSRunLoop-Private.h>
#import <MulleObjCTimeFoundation/NSDate.h>

// this library
#import "mulle-windows-poll.h"

// Windows headers
#include <windows.h>

#include <limits.h>
#include <stdlib.h>
#include <string.h>


//
// The descriptors registered for one run loop mode. The POSIX side keeps the
// same information in a fd_set; here it is a plain list, because the actual
// waiting is done by mulle_windows_poll, which wants a pollfd-like array.
//
struct windows_mode
{
   int      *handles;
   int      count;
   int      capacity;
   int      space[ 8];
};


static void   windows_mode_init( struct windows_mode *ctxt)
{
   ctxt->handles  = ctxt->space;
   ctxt->count    = 0;
   ctxt->capacity = 8;
}


static void   windows_mode_done( struct windows_mode *ctxt)
{
   if( ctxt->handles && ctxt->handles != ctxt->space)
      free( ctxt->handles);

   ctxt->handles  = NULL;
   ctxt->count    = 0;
   ctxt->capacity = 0;
}


static int   windows_mode_index( struct windows_mode *ctxt, int fd)
{
   int   i;

   for( i = 0; i < ctxt->count; i++)
      if( ctxt->handles[ i] == fd)
         return( i);
   return( -1);
}


static void   windows_mode_add( struct windows_mode *ctxt, int fd)
{
   int   *handles;

   if( windows_mode_index( ctxt, fd) >= 0)
      return;

   if( ctxt->count == ctxt->capacity)
   {
      handles = malloc( 2 * ctxt->capacity * sizeof( int));
      if( ! handles)
         return;

      memcpy( handles, ctxt->handles, ctxt->count * sizeof( int));
      if( ctxt->handles != ctxt->space)
         free( ctxt->handles);

      ctxt->handles  = handles;
      ctxt->capacity = 2 * ctxt->capacity;
   }

   ctxt->handles[ ctxt->count++] = fd;
}


static void   windows_mode_remove( struct windows_mode *ctxt, int fd)
{
   int   i;

   i = windows_mode_index( ctxt, fd);
   if( i < 0)
      return;

   ctxt->count--;
   if( i != ctxt->count)
      ctxt->handles[ i] = ctxt->handles[ ctxt->count];
}


//
// A negative interval (the date has passed) is zero. Very distant dates must
// not overflow the DWORD/int used for the wait.
//
static int   millisecondsForInterval( NSTimeInterval interval)
{
   double   ms;

   if( interval <= 0.0)
      return( 0);

   ms = interval * 1000.0;
   if( ms >= (double) INT_MAX)
      return( INT_MAX);
   return( (int) ms);
}


@implementation NSRunLoop( Windows)

- (void) _finalizeWindows:(struct windows_mode *) ctxt
{
   if( ! ctxt)
      return;

   windows_mode_done( ctxt);
   MulleObjCInstanceDeallocateMemory( self, ctxt);
}


- (void) _initializeRunLoopMode:(struct MulleRunLoopMode *) mode
{
   struct windows_mode   *ctxt;

   ctxt = MulleObjCInstanceAllocateMemory( self, sizeof( struct windows_mode));
   windows_mode_init( ctxt);

   mode->osspecific         = ctxt;
   mode->osspecificFinalize = @selector( _finalizeWindows:);
}


- (struct windows_mode *) _windowsModeForRunLoopMode:(struct MulleRunLoopMode *) mode
{
   struct windows_mode   *ctxt;

   ctxt = mode->osspecific;
   if( ! ctxt)
   {
      [self _initializeRunLoopMode:mode];
      ctxt = mode->osspecific;
   }
   return( ctxt);
}


//
// The generic layer declares this, but only the platform can say where the
// descriptor list for a mode lives.
//
- (void) _addFileDescriptor:(int) fd
                    forMode:(struct MulleRunLoopMode *) mode
{
   if( fd < 0 || ! mode)
      return;

   windows_mode_add( [self _windowsModeForRunLoopMode:mode], fd);
}


//
// NSFileHandle( NSRunLoop) registers its handles this way. The handle table
// is keyed by descriptor, which is what the notification below looks up.
//
- (void) _addObject:(NSObject <_NSFileDescriptor> *) handle
            forMode:(NSRunLoopMode) modeName
{
   struct MulleRunLoopMode   *mode;
   NSInteger                 fd;

   if( ! handle || ! modeName)
      return;

   fd = [handle fileDescriptor];
   if( fd < 0 || fd > INT_MAX)
      return;

   NSMapInsertKnownAbsent( _fileHandleTable, (void *) (intptr_t) fd, handle);

   mode = [self mulleRunLoopModeForMode:modeName];
   if( mode)
      [self _addFileDescriptor:(int) fd
                       forMode:mode];
}


#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wmulle-method-implementation"
- (enum MulleRunLoopInputState) _acceptInputForRunLoopMode:(struct MulleRunLoopMode *) mode
                                                beforeDate:(NSDate *) date
{
   struct mulle_windows_pollfd   *fds;
   struct windows_mode           *ctxt;
   NSTimeInterval                interval;
   NSTimeInterval                now;
   int                           rval;
   int                           timeout_ms;
   int                           i;
   NSTimer                       *firstTimer;
   id                            handle;

   if( ! mode)
      return( MulleRunLoopNoTimersOrInputLeft);

   // Send messages first
   [self _sendMessagesOfRunLoopMode:mode];

   // because we mix timers inbetween we have to loop to here again
loop:
   // now fire all the timers that we have
   now = [NSDate timeIntervalSinceReferenceDate];
   [self _fireTimersOfRunLoopMode:mode
                     timeInterval:now];

   ctxt = [self _windowsModeForRunLoopMode:mode];

   firstTimer = nil;
   timeout_ms = -1;
   if( date)
   {
      interval   = [date timeIntervalSinceReferenceDate] - now;
      timeout_ms = millisecondsForInterval( interval);

      // Check if we have a timer that fires before the date
      firstTimer = [self _firstTimerToFireOfRunLoopMode:mode];
      if( firstTimer)
      {
         interval = [[firstTimer fireDate] timeIntervalSinceReferenceDate] - now;
         if( millisecondsForInterval( interval) <= timeout_ms)
            timeout_ms = millisecondsForInterval( interval);
         else
            firstTimer = nil;   // timer fires after the date, not of interest
      }
      else
      {
         // No timer and no descriptors? Nothing to wait for
         if( ! ctxt->count)
            return( MulleRunLoopNoTimersOrInputLeft);
      }
   }

   // No descriptors, just sleep
   if( ! ctxt->count)
   {
      // A pending timer must be waited for, even if its timeout rounded
      // down to zero milliseconds, otherwise it would never fire
      if( firstTimer)
      {
         Sleep( timeout_ms > 0 ? (DWORD) timeout_ms : 1);
         goto loop;
      }

      if( ! timeout_ms)
         return( MulleRunLoopInputReceived);

      Sleep( timeout_ms < 0 ? 100 : (DWORD) timeout_ms);
      return( MulleRunLoopTimeout);
   }

   fds = malloc( ctxt->count * sizeof( struct mulle_windows_pollfd));
   if( ! fds)
      return( MulleRunLoopTimeout);

   for( i = 0; i < ctxt->count; i++)
   {
      fds[ i].handle  = (intptr_t) ctxt->handles[ i];
      fds[ i].events  = MULLE_WINDOWS_POLLIN;
      fds[ i].revents = 0;
   }

   rval = mulle_windows_poll( fds, (unsigned int) ctxt->count, timeout_ms);
   if( rval <= 0)
   {
      free( fds);

      if( rval == 0 && firstTimer)
         goto loop;

      return( MulleRunLoopTimeout);
   }

   // timeout: mark the ready handles and let them notify the run loop
   [_readyHandles removeAllObjects];
   for( i = 0; i < ctxt->count; i++)
   {
      if( ! fds[ i].revents)
         continue;

      handle = NSMapGet( _fileHandleTable, (void *) (intptr_t) ctxt->handles[ i]);
      if( handle)
         [_readyHandles addObject:handle];
   }
   free( fds);

   [_readyHandles makeObjectsPerformSelector:@selector( _notifyWithRunLoop:)
                                  withObject:self];

   return( MulleRunLoopInputReceived);
}
#pragma GCC diagnostic pop

@end
