/*
 *  MulleFoundation - the mulle-objc class library
 *
 *  NSString+Windows.m is a part of MulleObjCOSFoundation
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


@implementation NSString( Windows)

@dependency NSString( OSBase);


- (NSUInteger) cStringLength
{
   return( [self mulleUTF8StringLength]);
}


- (char *) cString
{
   return( (char *) [self UTF8String]);
}


// GetACP() is the code page that the char * strings handed to the Win32 API
// are encoded in. Only a code page this library has a converter for is
// reported, anything else falls back to UTF-8 (and the lossy conversion).
static NSStringEncoding   mulle_windows_cstring_encoding( void)
{
   switch( GetACP())
   {
   case 28591 : return( NSISOLatin1StringEncoding);
   }
   return( NSUTF8StringEncoding);
}


- (NSStringEncoding) _cStringEncoding
{
   return( mulle_windows_cstring_encoding());
}


+ (NSStringEncoding) defaultCStringEncoding
{
   return( mulle_windows_cstring_encoding());
}


#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wmulle-method-implementation"
- (BOOL) isAbsolutePath
{
   NSUInteger   len;
   unichar      c;

   len = [self length];
   if( len == 0)
      return( NO);

   // Check for forward slash (Unix-style)
   c = [self characterAtIndex:0];
   if( c == '/')
      return( YES);

   // Check for drive letter (C:, Z:, etc.)
   if( len >= 2)
   {
      unichar   second;

      second = [self characterAtIndex:1];
      if( second == ':' && ((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z')))
         return( YES);
   }

   return( NO);
}
#pragma GCC diagnostic pop

@end


@implementation NSString( FileSystemString)


- (NSString *) mulleUnixFileSystemString
{
   NSString   *converted;
   unichar    drive;

   // Replace \ with /
   converted = [self stringByReplacingOccurrencesOfString:@"\\"
                                               withString:@"/"];

   // Convert Windows drive path: C:/path -> /c/path (lowercase, no colon)
   if( [converted length] >= 2 && [converted characterAtIndex:1] == ':')
   {
      drive = [converted characterAtIndex:0];
      if( (drive >= 'A' && drive <= 'Z') || (drive >= 'a' && drive <= 'z'))
      {
         // Lowercase the drive letter and remove colon
         drive = (drive >= 'A' && drive <= 'Z') ? (drive + 32) : drive;
         converted = [NSString stringWithFormat:@"/%c%@",
                      (char) drive,
                      [converted substringFromIndex:2]];
      }
   }
   return( converted);
}


- (NSString *) mulleWindowsFileSystemString
{
   NSString   *converted;
   unichar    drive;

   // Replace / with backslash (adversarial C compiler protection)
   converted = [self stringByReplacingOccurrencesOfString:@"/"
                                               withString:@"\\"];

   // Convert /c/path to C:/path (uppercase drive, add colon)
   if( [self length] >= 2 && [converted characterAtIndex:0] == '\\')
   {
      drive = [self characterAtIndex:1];
      if( (drive >= 'A' && drive <= 'Z') || (drive >= 'a' && drive <= 'z'))
      {
         // Check if it's a drive letter (either /c or /c/...)
         if( [converted length] == 2 || [converted characterAtIndex:2] == '\\')
         {
            // Uppercase the drive letter and add colon
            drive = (drive >= 'a' && drive <= 'z') ? (drive - 32) : drive;
            converted = [NSString stringWithFormat:@"%c:%@",
                         (char) drive,
                         [converted substringFromIndex:2]];
         }
      }
   }
   return( converted);
}


@end
