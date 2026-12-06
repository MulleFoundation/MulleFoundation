/*
 *  MulleFoundation - the mulle-objc class library
 *
 *  NSData+Windows.m is a part of MulleObjCOSFoundation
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
#import "NSErrorWindows.h"
#import "NSFileManager+Windows.h"
#import <MulleObjCOSBaseFoundation/NSPageAllocation-Private.h>

// Windows headers
#include <windows.h>


@implementation NSData( Windows)

+ (void) load
{
   _MulleObjCSetPageSize( mulle_mmap_get_system_pagesize());
}


- (instancetype) initWithContentsOfFile:(NSString *) path
{
   struct mulle_allocator   *allocator;
   HANDLE                   hFile;
   DWORD                    fileSize, bytesRead;
   char                     *buf;
   mulle_utf16_t            *widePath;

   MulleObjCSetWindowsErrorDomain();

   allocator = MulleObjCInstanceGetAllocator( self);
   widePath  = [[NSFileManager defaultManager] fileSystemRepresentationUTF16WithPath:path];

   hFile = CreateFileW( (WCHAR *) widePath,
                        GENERIC_READ,
                        FILE_SHARE_READ,
                        NULL,
                        OPEN_EXISTING,
                        FILE_ATTRIBUTE_NORMAL,
                        NULL);

   if( hFile == INVALID_HANDLE_VALUE)
   {
      [self release];
      return( nil);
   }

   fileSize = GetFileSize( hFile, NULL);
   if( fileSize == INVALID_FILE_SIZE)
   {
      CloseHandle( hFile);
      [self release];
      return( nil);
   }

   if( fileSize == 0)
   {
      CloseHandle( hFile);
      return( [self mulleInitWithBytesNoCopy:NULL length:0 allocator:NULL]);
   }

   buf = mulle_allocator_malloc( allocator, fileSize);
   if( ! buf)
   {
      CloseHandle( hFile);
      [self release];
      return( nil);
   }

   if( ! ReadFile( hFile, buf, fileSize, &bytesRead, NULL) || bytesRead != fileSize)
   {
      mulle_allocator_free( allocator, buf);
      CloseHandle( hFile);
      [self release];
      return( nil);
   }

   CloseHandle( hFile);

   return( [self mulleInitWithBytesNoCopy:buf
                                   length:fileSize
                                allocator:allocator]);
}


- (BOOL) writeToFile:(NSString *) path
          atomically:(BOOL) flag
{
   NSFileManager       *manager;
   NSString            *new_path;
   HANDLE              hFile;
   DWORD               bytesWritten;
   struct mulle_data   data;
   BOOL                success;
   mulle_utf16_t       *widePath;

   MulleObjCSetWindowsErrorDomain();

   manager  = [NSFileManager defaultManager];
   new_path = flag ? [path stringByAppendingString:@"~"] : path;
   widePath = [manager fileSystemRepresentationUTF16WithPath:new_path];

   hFile = CreateFileW( (WCHAR *) widePath,
                        GENERIC_WRITE,
                        0,
                        NULL,
                        CREATE_ALWAYS,
                        FILE_ATTRIBUTE_NORMAL,
                        NULL);

   if( hFile == INVALID_HANDLE_VALUE)
      return( NO);

   data    = [self mulleCData];
   success = WriteFile( hFile, data.bytes, data.length, &bytesWritten, NULL);
   CloseHandle( hFile);

   if( ! success || bytesWritten != data.length)
      return( NO);

   if( ! flag)
      return( YES);

   // Atomic write: rename temp file to final name
   {
      mulle_utf16_t   *wideFinal;

      wideFinal = [manager fileSystemRepresentationUTF16WithPath:path];
      DeleteFileW( (WCHAR *) wideFinal);
      success = MoveFileW( (WCHAR *) widePath, (WCHAR *) wideFinal);
   }

   return( success ? YES : NO);
}


- (BOOL) writeToFile:(NSString *) path
          atomically:(BOOL) flag
               error:(NSError **) p_error
{
   if( [self writeToFile:path
              atomically:flag])
      return( YES);

   if( p_error)
      *p_error = MulleObjCExtractError();
   return( NO);
}

@end
