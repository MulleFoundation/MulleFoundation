//
//  MulleObjCUnarchiver.m
//  MulleObjCArchiverFoundation
//
//  Copyright (c) 2021 Nat! - Mulle kybernetiK.
//  Copyright (c) 2016 Codeon GmbH.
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
#pragma clang diagnostic ignored "-Wparentheses"

#import "MulleObjCUnarchiver.h"

// other files in this library
#import "MulleObjCArchiver-Private.h"
#include "mulle-buffer-archiver.h"

// other libraries of MulleObjCArchiverFoundation
#import "import-private.h"


// std-c and dependencies


// what's the point of this warning, anyway ?
#pragma clang diagnostic ignored "-Wint-to-void-pointer-cast"


// per object completion state, keyed by the object table index
enum
{
   MulleObjCUnarchiverStateClassCluster = 0x10,
   MulleObjCUnarchiverStateInitializing = 0x1,
   MulleObjCUnarchiverStateInitialized  = 0x2,
   MulleObjCUnarchiverStateDecoding     = 0x4,
   MulleObjCUnarchiverStateDecoded      = 0x8
};


@implementation MulleObjCUnarchiver

+ (id) unarchiveObjectWithData:(NSData *) data
{
   MulleObjCUnarchiver   *unarchiver;

   unarchiver = [[[(id) self alloc] initForReadingWithData:data] autorelease];
   return( [unarchiver decodeObject]);
}


- (void) mulleSetSharesDecodedData:(BOOL) flag
{
   _sharesDecodedData = flag;
}


- (BOOL) mulleSharesDecodedData
{
   return( _sharesDecodedData);
}


- (NSData *) mulleArchiveData
{
   return( _data);
}


- (BOOL) atEnd
{
   return( mulle_buffer_is_full( &_buffer));
}


- (NSString *) classNameDecodedForArchiveClassName:(NSString *) archiveName
{
   char   *s;

   s = NSMapGet( _classNameSubstitutions, [archiveName UTF8String]);
   if( ! s)
      return( nil);

   return( [NSString stringWithUTF8String:s]);
}


//
// class level substitutions, as on Apple. The mapping is stored in a class
// property, so the runtime allocates the storage and activates the per-class
// classproperty lock. All access goes through the canonical MulleObjCUnarchiver
// class so that subclasses (NSUnarchiver, NSKeyedUnarchiver) share one mapping.
//
+ (void) decodeClassName:(NSString *) archiveName
             asClassName:(NSString *) runtimeName
{
   NSMapTable   *table;

   if( ! [runtimeName length] || ! [archiveName length])
      [NSException raise:NSInvalidArgumentException
                  format:@"empty class name"];

   [MulleObjCUnarchiver lock];

   table = [MulleObjCUnarchiver globalClassNameSubstitutions];
   if( ! table)
   {
      table = MulleObjCMapTableCreate( mulle_container_keycallback_copied_cstring,
                                       mulle_container_valuecallback_copied_cstring,
                                       16);
      [MulleObjCUnarchiver setGlobalClassNameSubstitutions:table];
   }
   NSMapInsert( table, [archiveName UTF8String], [runtimeName UTF8String]);

   [MulleObjCUnarchiver unlock];
}


+ (NSString *) classNameDecodedForArchiveClassName:(NSString *) archiveName
{
   NSMapTable   *table;
   char         *s;

   [MulleObjCUnarchiver lock];
   table = [MulleObjCUnarchiver globalClassNameSubstitutions];
   s     = table ? NSMapGet( table, [archiveName UTF8String]) : NULL;
   [MulleObjCUnarchiver unlock];

   if( ! s)
      return( nil);

   return( [NSString stringWithUTF8String:s]);
}


+ (void) deinitialize
{
   NSMapTable   *table;

   table = [MulleObjCUnarchiver globalClassNameSubstitutions];
   if( table)
   {
      [MulleObjCUnarchiver setGlobalClassNameSubstitutions:NULL];
      MulleObjCMapTableFree( table);
   }
}


- (void) decodeClassName:(NSString *) archiveName
             asClassName:(NSString *) runtimeName
{
   NSParameterAssert( [runtimeName length]);
   NSParameterAssert( [archiveName length]);

   NSMapInsert( _classNameSubstitutions,
               [archiveName UTF8String],
               [runtimeName UTF8String]);
}


- (void) replaceObject:(id) original
            withObject:(id) replacement
{
   NSMapInsert( _objectSubstitutions,  original, replacement);
}


#pragma mark - reading

static int   check_header_8( struct mulle_buffer *buffer, char *expect)
{
   char  header[ 8];

   if( mulle_buffer_next_bytes( buffer, header, 8) < 0)
      return( NO);
   if( memcmp( header, expect, 8))
      return( NO);

   return( YES);
}


- (BOOL) _nextClassTable
{
   Class                   cls;
   NSInteger               version;
   char                    *name;
   char                    *substitution;
   mulle_objc_uniqueid_t   clshash;
   struct blob             *blob;
   unsigned int            i, n;
   unsigned int            name_index;

   if( ! check_header_8( &_buffer, "**cls**"))
      return( NO);

   n = (unsigned int) mulle_buffer_next_integer( &_buffer);
   for( i = 0; i < n; i++)
   {
      version    = (NSUInteger) mulle_buffer_next_integer( &_buffer);
      (void) mulle_buffer_next_integer( &_buffer); // ivarhash
      name_index = (unsigned int) mulle_buffer_next_integer( &_buffer);

      // write down class name
      blob = NSMapGet( _blobs, (void *) name_index);
      if( ! blob)
         return( NO);

      name = blob->_storage;
      substitution = NSMapGet( _classNameSubstitutions, name);
      if( ! substitution)
      {
         NSMapTable   *table;

         [MulleObjCUnarchiver lock];
         table        = [MulleObjCUnarchiver globalClassNameSubstitutions];
         substitution = table ? NSMapGet( table, name) : NULL;
         [MulleObjCUnarchiver unlock];
      }
      if( substitution)
         name = substitution;

      clshash = mulle_objc_uniqueid_from_string( name);
      cls     = _mulle_objc_universe_lookup_infraclass( MulleObjCObjectGetUniverse( self) ,
                                                        clshash);
      if( ! cls)
         return( NO);

      if( [cls version] < version)
         return( NO);

      // for safety, check that name also matches
      if( strcmp( _mulle_objc_infraclass_get_name( cls), name))
         return( NO);

      // warn if ivarhash differs in debug mode

      NSMapInsert( _classes, (void *) (i + 1), cls);
   }
   return( YES);
}


//
// objects are kept in _objects retained, until the archiver deallocs
//
- (BOOL) _nextObjectTable
{
   Class          cls;
   id             obj;
   size_t         offset;
   unsigned int   cls_index;
   unsigned int   i, n;

   if( ! check_header_8( &_buffer, "**obj**"))
      return( NO);

   n = (unsigned int) mulle_buffer_next_integer( &_buffer);
   for( i = 0; i < n; i++)
   {
      cls_index = (unsigned int) mulle_buffer_next_integer( &_buffer);
      offset    = (size_t) mulle_buffer_next_integer( &_buffer);

      // write down class name
      cls = NSMapGet( _classes, (void *) cls_index);
      if( ! cls)
         return( NO);

      obj = [cls alloc];  // don't replace yet
      NSMapInsert( _objects, (void *) (i + 1), (void *) obj);
      NSMapInsert( _offsets, (void *) (i + 1), (void *) offset);
   }
   return( YES);
}


static inline void
   setObjectState( NSMapTable *states, void *key, void *state)
{
   NSMapRemove( states, key);
   NSMapInsert( states, key, state);
}


#pragma mark - object completion
//
// Objects are brought to a complete state (initialized and, for class
// clusters, decoded) lazily, on first reference. This guarantees that an
// object returned by -decodeObject is always usable, even when it is read
// from within another object's -initWithCoder:/-decodeWithCoder:.
//
// Pass 1 (-_initObjects) still initializes every class cluster up front, so
// object identities (substitution) are fixed before any reference is
// captured. The remaining initialization and all decoding happens through
// _completeObjectAtIndex:, which recurses through references.
//

- (id) _initializeObjectAtIndex:(unsigned int) obj_index
{
   id         obj;
   id         inited;
   intptr_t   state;
   size_t     memo;
   size_t     offset;

   state = (intptr_t) NSMapGet( _states, (void *) obj_index);

   obj    = (id) NSMapGet( _objects, (void *) obj_index);
   offset = (size_t) NSMapGet( _offsets, (void *) obj_index);

   setObjectState( _states, (void *) obj_index,
                (void *) (state | MulleObjCUnarchiverStateInitializing));

   memo = mulle_buffer_get_seek( &_buffer);
   if( ! offset || mulle_buffer_set_seek( &_buffer, offset, MULLE_BUFFER_SEEK_SET))
      [NSException raise:NSInconsistentArchiveException
                  format:@"archive damaged"];

   inited = [self _initObject:obj];

   mulle_buffer_set_seek( &_buffer, memo, MULLE_BUFFER_SEEK_SET);

   // obj may very well be dead here
   if( ! inited)
      [NSException raise:NSInconsistentArchiveException
                  format:@"%@ returned nil from initWithCoder:", [obj class]];

   if( inited != obj)
   {
      if( ! (state & MulleObjCUnarchiverStateClassCluster))
         [NSException raise:NSInconsistentArchiveException
                     format:@"%@ must implement -decodeWithCoder: if it wants "
                             "to return a different object than self", [obj class]];

      NSMapRemove( _objects, (void *) obj_index);
      NSMapInsert( _objects, (void *) obj_index, inited);
      obj = inited;
   }

   state = (intptr_t) NSMapGet( _states, (void *) obj_index);
   state = (state | MulleObjCUnarchiverStateInitialized) & ~MulleObjCUnarchiverStateInitializing;
   setObjectState( _states, (void *) obj_index, (void *) state);
   return( obj);
}


- (void) _decodeObjectAtIndex:(unsigned int) obj_index
{
   id         obj;
   size_t     memo;
   size_t     offset;
   intptr_t   state;

   obj    = (id) NSMapGet( _objects, (void *) obj_index);
   offset = (size_t) NSMapGet( _offsets, (void *) obj_index);

   state = (intptr_t) NSMapGet( _states, (void *) obj_index);
   setObjectState( _states, (void *) obj_index,
                (void *) (state | MulleObjCUnarchiverStateDecoding));

   memo = mulle_buffer_get_seek( &_buffer);
   if( ! offset || mulle_buffer_set_seek( &_buffer, offset, MULLE_BUFFER_SEEK_SET))
      [NSException raise:NSInconsistentArchiveException
                  format:@"archive damaged"];

   [obj decodeWithCoder:self];

   mulle_buffer_set_seek( &_buffer, memo, MULLE_BUFFER_SEEK_SET);

   state = (intptr_t) NSMapGet( _states, (void *) obj_index);
   state = (state | MulleObjCUnarchiverStateDecoded) & ~MulleObjCUnarchiverStateDecoding;
   setObjectState( _states, (void *) obj_index, (void *) state);
}


- (id) _completeObjectAtIndex:(unsigned int) obj_index
{
   intptr_t   state;

   state = (intptr_t) NSMapGet( _states, (void *) obj_index);

   //
   // an object that is currently being initialized or decoded is returned as
   // is. this is how cycles and self references get resolved.
   //
   if( state & (MulleObjCUnarchiverStateInitializing |
                MulleObjCUnarchiverStateDecoding))
      return( (id) NSMapGet( _objects, (void *) obj_index));

   if( ! (state & MulleObjCUnarchiverStateInitialized))
   {
      (void) [self _initializeObjectAtIndex:obj_index];
      state = (intptr_t) NSMapGet( _states, (void *) obj_index);
   }

   if( (state & MulleObjCUnarchiverStateClassCluster) &&
       ! (state & MulleObjCUnarchiverStateDecoded))
      [self _decodeObjectAtIndex:obj_index];

   return( (id) NSMapGet( _objects, (void *) obj_index));
}


- (void) _initObjects
{
   id                          obj;
   NSMapEnumerator             rover;
   size_t                      memo;
   struct mulle_allocator      *allocator;
   struct mulle_pointerarray   regular;
   void                        *obj_index;

   allocator = MulleObjCInstanceGetAllocator( self);
   _mulle_pointerarray_init( &_classcluster, 1024, allocator);
   _mulle_pointerarray_init( &regular, 1024, allocator);

   //
   // separate objects with do decodeWithCoder: from those who don't
   //
   rover = NSEnumerateMapTable( _objects);
   while( NSNextMapEnumeratorPair( &rover, &obj_index, (void **) &obj))
   {
      assert( obj_index);
      if( [obj respondsToSelector:@selector( decodeWithCoder:)])
      {
         setObjectState( _states, (void *) obj_index,
                      (void *) (intptr_t) MulleObjCUnarchiverStateClassCluster);
         _mulle_pointerarray_add( &_classcluster, (void *) obj_index);
      }
      else
         _mulle_pointerarray_add( &regular, (void *) obj_index);
   }
   NSEndMapTableEnumeration( &rover);

   memo  = mulle_buffer_get_seek( &_buffer);

   /* do class cluster objects, that may change self */

   assert( ! _initClassCluster);

   _initClassCluster = YES;

   mulle_pointerarray_for( &_classcluster, obj_index)
      [self _initializeObjectAtIndex:(unsigned int) (uintptr_t) obj_index];

   _initClassCluster = NO;

   //
   // now complete everything. regular objects get initialized, class clusters
   // (already initialized above) get decoded. References encountered while
   // doing so are completed on demand.
   //
   mulle_pointerarray_for( &_classcluster, obj_index)
      (void) [self _completeObjectAtIndex:(unsigned int) (uintptr_t) obj_index];

   mulle_pointerarray_for( &regular, obj_index)
      (void) [self _completeObjectAtIndex:(unsigned int) (uintptr_t) obj_index];

   mulle_pointerarray_done( &regular);
   mulle_pointerarray_done( &_classcluster);

   mulle_buffer_set_seek( &_buffer, memo, MULLE_BUFFER_SEEK_SET);
}


- (BOOL) _nextSelectorTable
{
   mulle_objc_methodid_t   sel;
   struct blob             *blob;
   unsigned int            i, n;
   unsigned int            sel_index;

   if( ! check_header_8( &_buffer, "**sel**"))
      return( NO);

   n = (unsigned int) mulle_buffer_next_integer( &_buffer);
   for( i = 0; i < n; i++)
   {
      // the selector name is stored as a blob reference (one integer)
      sel_index = (unsigned int) mulle_buffer_next_integer( &_buffer);

      blob = NSMapGet( _blobs, (void *) sel_index);
      if( ! blob)
         return( NO);

      sel = mulle_objc_uniqueid_from_string( blob->_storage);
      NSMapInsert( _selectors, (void *) (i + 1), (void *) sel);
   }
   return( YES);
}


- (BOOL) _nextBlobTable
{
   size_t                   len;
   struct blob              *blob;
   struct mulle_allocator   *allocator;
   unsigned int             i, n;
   void                     *bytes;

   if( ! check_header_8( &_buffer, "**blb**"))
      return( NO);

   allocator = MulleObjCInstanceGetAllocator( self);

   n = (unsigned int) mulle_buffer_next_integer( &_buffer);
   for( i = 0; i < n; i++)
   {
      len = mulle_buffer_next_integer( &_buffer);
      if( ! len)
         return( NO);

      bytes = mulle_buffer_reference_bytes( &_buffer, len);
      if( ! bytes)
         return( NO);

      blob           = mulle_allocator_malloc( allocator, sizeof( struct blob));
      blob->_storage = bytes;
      blob->_length  = len;

      NSMapInsert( _blobs, (void *) (i + 1), blob);
   }
   return( YES);
}


- (BOOL) _readHeader
{
   char       header[ 16];
   NSInteger  version;

   if( mulle_buffer_next_bytes( &_buffer, header, 16) < 0)
      return( NO);
   if( memcmp( header, "mulle-obj-stream", 16))
      return( NO);

   version =  mulle_buffer_next_integer( &_buffer);
   if( version != [self systemVersion])
      return( NO);

   return( YES);
}


- (BOOL) _startDecode
{
   size_t   startData;
   size_t   startSelector;
   size_t   startBlob;

   [self _readHeader];

   // read table offsets at end
   mulle_buffer_set_seek( &_buffer, -(long) (sizeof( long long) * 5 + 8), MULLE_BUFFER_SEEK_END);

   if( ! check_header_8( &_buffer, "**off**"))
      return( NO);

   startData     = mulle_buffer_next_long_long( &_buffer);
   _startObject  = mulle_buffer_next_long_long( &_buffer);
   _startClass   = mulle_buffer_next_long_long( &_buffer);
   startSelector = mulle_buffer_next_long_long( &_buffer);
   startBlob     = mulle_buffer_next_long_long( &_buffer);

   if( _startClass < _startObject)
      return( NO);
   if( startSelector < _startClass)
      return( NO);
   if( startBlob < startSelector)
      return( NO);

   mulle_buffer_set_seek( &_buffer, startBlob, MULLE_BUFFER_SEEK_SET);
   if( ! [self _nextBlobTable])
      return( NO);

   mulle_buffer_set_seek( &_buffer, startSelector, MULLE_BUFFER_SEEK_SET);
   if( ! [self _nextSelectorTable])
      return( NO);

   //
   // the class and object tables are not parsed here, but delayed until the
   // first -decodeObject. This gives the user a chance to set up class name
   // substitutions (-decodeClassName:asClassName:) after -init that must be
   // honoured when the classes are resolved.
   //
   mulle_buffer_set_seek( &_buffer, startData, MULLE_BUFFER_SEEK_SET);
   return( check_header_8( &_buffer, "**dta**"));
}


- (BOOL) _parseObjectTables
{
   size_t   memo;
   BOOL     ok;

   memo = mulle_buffer_get_seek( &_buffer);
   ok   = YES;

   mulle_buffer_set_seek( &_buffer, _startClass, MULLE_BUFFER_SEEK_SET);
   if( ! [self _nextClassTable])
      ok = NO;
   else
   {
      mulle_buffer_set_seek( &_buffer, _startObject, MULLE_BUFFER_SEEK_SET);
      if( ! [self _nextObjectTable])
         ok = NO;
   }

   mulle_buffer_set_seek( &_buffer, memo, MULLE_BUFFER_SEEK_SET);
   return( ok);
}


- (instancetype) initForReadingWithData:(NSData *) data
{
   struct mulle_allocator   *allocator;

   [super init];

   allocator  = MulleObjCInstanceGetAllocator( self);
   _objects   = MulleObjCMapTableCreateWithAllocator( NSIntegerMapKeyCallBacks,
                                                NSNonRetainedObjectMapValueCallBacks,
                                                16,
                                                allocator);
   _offsets   = MulleObjCMapTableCreateWithAllocator( NSIntegerMapKeyCallBacks,
                                                mulle_container_valuecallback_intptr,
                                                16,
                                                allocator);
   _states    = MulleObjCMapTableCreateWithAllocator( NSIntegerMapKeyCallBacks,
                                                mulle_container_valuecallback_intptr,
                                                16,
                                                allocator);
   _classes   = MulleObjCMapTableCreateWithAllocator( NSIntegerMapKeyCallBacks,
                                                NSNonRetainedObjectMapValueCallBacks,
                                                16,
                                                allocator);
   _selectors = MulleObjCMapTableCreateWithAllocator( NSIntegerMapKeyCallBacks,
                                                NSIntegerMapValueCallBacks,
                                                16,
                                                allocator);
   _blobs     = MulleObjCMapTableCreateWithAllocator( NSIntegerMapKeyCallBacks,
                                                NSOwnedPointerMapValueCallBacks,
                                                16,
                                                allocator);

   _classNameSubstitutions = MulleObjCMapTableCreateWithAllocator( mulle_container_keycallback_copied_cstring,
                                                             mulle_container_valuecallback_copied_cstring,
                                                             16,
                                                             allocator);
   _objectSubstitutions    = MulleObjCMapTableCreateWithAllocator( NSObjectMapKeyCallBacks,
                                                             NSObjectMapValueCallBacks,
                                                             16,
                                                             allocator);
   _data = [data retain];

   mulle_buffer_init_inflexible_with_static_bytes( &_buffer, [data bytes], [data length]);

   if( ! [self _startDecode])
   {
      [self release];
      return( nil);
   }
   return( self);
}


- (void) dealloc
{
   NSMapEnumerator   rover;
   id                obj;

   [_data release];

   // go over objects and release them
   rover = NSEnumerateMapTable( _objects);
   while( NSNextMapEnumeratorPair( &rover, NULL, (void **) &obj))
      [obj release];
   NSEndMapTableEnumeration( &rover);
   NSFreeMapTable( _objects);

   NSFreeMapTable( _objectSubstitutions);
   NSFreeMapTable( _classNameSubstitutions);

   NSFreeMapTable( _blobs);
   NSFreeMapTable( _selectors);
   NSFreeMapTable( _classes);
   NSFreeMapTable( _offsets);
   NSFreeMapTable( _states);

   mulle_buffer_done( &_buffer);
   [super dealloc];
}



#pragma mark - reading code

- (struct blob *) _nextBlob
{
   unsigned int   blob_index;
   struct blob    *blob;

   blob_index = (unsigned int) mulle_buffer_next_integer( &_buffer);
   if( ! blob_index)
      return( NULL);

   blob = NSMapGet( _blobs, (void *) blob_index);
   if( ! blob)
      [NSException raise:NSInconsistentArchiveException
                  format:@"archive damaged"];

   return( blob);
}


- (char *) _nextUTF8String
{
   struct blob    *blob;

   blob = [self _nextBlob];
   return( blob ? blob->_storage : NULL);
}


- (instancetype) _initObject:(id) obj
{
   return( [obj initWithCoder:self]);
}


- (id) _nextObject
{
   unsigned int   obj_index;
   id             obj;
   id             replacement;

   // do this delayed, so we pick up changes to the archiver from the user
   if( ! _inited)
   {
      _inited = YES;
      if( ! [self _parseObjectTables])
         [NSException raise:NSInconsistentArchiveException
                     format:@"archive damaged"];
      [self _initObjects];
   }

   obj_index = (unsigned int) mulle_buffer_next_integer( &_buffer);
   if( ! obj_index)
      return( nil);

   obj = NSMapGet( _objects, (void *) obj_index);
   if( ! obj)
      [NSException raise:NSInconsistentArchiveException
                  format:@"archive damaged at object #%ld", (long) obj_index];

   //
   // during pass 1 identities are still being fixed, so completion is not
   // allowed yet (and a class cluster referencing objects in -initWithCoder:
   // is a bug)
   //
   if( _initClassCluster)
      assert( ! mulle_pointerarray_member( &_classcluster,
                                           (void *) (uintptr_t) obj_index)
              && "classcluster is deserializing objects in initWithCoder: "
                "instead of decodeWithCoder:");
   else
      obj = [self _completeObjectAtIndex:obj_index];

   // now substitute here (I guess)
   replacement = NSMapGet( _objectSubstitutions, obj);
   return( replacement ? replacement : obj);
}


- (Class) _nextClass
{
   unsigned int   cls_index;
   Class          cls;

   cls_index = (unsigned int) mulle_buffer_next_integer( &_buffer);
   if( ! cls_index)
      return( Nil);

   cls = NSMapGet( _classes, (void *) cls_index);
   if( ! cls)
      [NSException raise:NSInconsistentArchiveException
                  format:@"archive damaged"];
   return( cls);
}


- (SEL) _nextSelector
{
   unsigned int   sel_index;
   SEL            sel;

   sel_index = (unsigned int) mulle_buffer_next_integer( &_buffer);
   if( ! sel_index)
      return( (SEL) 0);

   sel = (SEL)(intptr_t) NSMapGet( _selectors, (void *) sel_index);
   if( ! sel)
      [NSException raise:NSInconsistentArchiveException
                  format:@"archive damaged"];
   return( sel);
}


- (void *) _decodeBytesWithReturnedLength:(NSUInteger *) len_p
{
   struct blob          *blob;
   static struct blob   empty_blob;

   blob = [self _nextBlob];

   if( ! blob)
      blob = &empty_blob;
   if( len_p)
      *len_p = blob->_length;

   return( blob->_storage);
}


// TODO: check that the integer we decode doesn't overflow
//       when deserializing 64 bit archives on 32 bit

- (void *) _decodeValueOfObjCType:(char *) type
                               at:(void *) p
{
   assert( type);
   assert( p);

   switch( *type)
   {
   case _C_BOOL     : *(BOOL *) p = (BOOL) mulle_buffer_next_byte( &_buffer);
                      return( (BOOL *) p + 1);
   case _C_CHR      : *(char *) p = (char) mulle_buffer_next_byte( &_buffer);
                      return( (char *) p + 1);

   case _C_UCHR     : *(unsigned char *) p = (unsigned char) mulle_buffer_next_byte( &_buffer);
                      return( (unsigned char *) p + 1);

   case _C_SHT      : *(short *) p = (short) mulle_buffer_next_integer( &_buffer);
                      return( (short *) p + 1);

   case _C_USHT     : *(unsigned short *) p = (unsigned short) mulle_buffer_next_integer( &_buffer);
                      return( (unsigned short *) p + 1);

   case _C_INT      : *(int *) p = (int) mulle_buffer_next_integer( &_buffer);
                      return( (int *) p + 1);

   case _C_UINT     : *(unsigned int *) p = (unsigned int) mulle_buffer_next_integer( &_buffer);
                      return( (unsigned int *) p + 1);

   case _C_LNG      : *(long *) p = (long) mulle_buffer_next_integer( &_buffer);
                      return( (long *) p + 1);

   case _C_ULNG     : *(unsigned long *) p = (unsigned long) mulle_buffer_next_integer( &_buffer);
                      return( (unsigned long *) p + 1);

   case _C_LNG_LNG  : *(long long *) p = (long long) mulle_buffer_next_integer( &_buffer);
                      return( (long long *) p + 1);

   case _C_ULNG_LNG : *(unsigned long long *) p = (unsigned long long) mulle_buffer_next_integer( &_buffer);
                      return( (unsigned long long *) p + 1);

   case _C_FLT      : *(float *) p = (float) mulle_buffer_next_float( &_buffer);
                      return( (float *) p + 1);

   case _C_DBL      : *(double *) p = (double) mulle_buffer_next_double( &_buffer);
                      return( (double *) p + 1);

#ifdef _C_LNG_DBL
   case _C_LNG_DBL  : *(long double *) p = (long double) mulle_buffer_next_long_double( &_buffer);
                      return( (long double *) p + 1);
#endif
   case _C_CHARPTR  : //assert( ! *(char **) p);  // leak protection
                      *(char **) p = MulleObjCInstanceDuplicateUTF8String( self, [self _nextUTF8String]); /* BUG! #1# */
                      return( (char *) p + 1);

   case _C_COPY_ID  :
   case _C_ID       : //assert( ! *(id *) p);  // leak protection
                      *(id *) p = [[self _nextObject] retain];
                      return( (id *) p + 1);

   case _C_ASSIGN_ID: *(id *) p = [self _nextObject];
                      return( (id *) p + 1);


   case _C_CLASS    : *(Class *) p = [self _nextClass];
                      return( (Class *) p + 1);

   case _C_SEL      : *(SEL *) p = [self _nextSelector];
                      return( (SEL *) p + 1);

   case _C_ARY_B    :
   {
      char     *s;
      char     c;
      size_t   i, n;

      n = 0;
      s = type + 1;

      //
      // we are dealing with something that looks like this
      // [2{test={MulleObjCRange=QQ}{?=b1}*[16c]}]
      // we parse the integer behind the '[' and then s points at the
      // item type, which is what has to be decoded repeatedly
      //
      assert( *s >= '0' && *s <= '9');

      for(;;)
      {
         c = *s;
         if( c < '0' || c > '9')
            break;
         n  = n * 10;
         n += c - '0';
         ++s;
      }

      n = (size_t) mulle_buffer_next_integer( &_buffer);
      for( i = 0; i < n; i++)
         p = [self _decodeValueOfObjCType:s
                                       at:p];
      return( p);
   }

   case _C_STRUCT_B :
   {
      //
      // we are dealing with something that looks like this
      // {test={MulleObjCRange=QQ}{?=b1}*[16c]}]
      // we parse behind the '='
      char     *s;

      s = type + 1;
      while( *s++ != '='); // we assume the encoding is friendly

      while( *s != _C_STRUCT_E)
      {
         p = [self _decodeValueOfObjCType:s
                                       at:p];
         s = NSGetSizeAndAlignment( s, NULL, NULL);
      }
      return( p);
   }

      // the smart thing would be to find the big
   case _C_UNION_B :
   {
      char         *s;
      char         *next;
      char         *max_type;
      NSUInteger   max_size;
      NSUInteger   size;

      s = type + 1;
      while( *s++ != '='); // we assume the encoding is friendly

      next     = s;
      max_size = 0;
      max_type = s;

      while( *next != _C_UNION_E)
      {
         char   *member;

         member = next;
         next   = NSGetSizeAndAlignment( next, &size, NULL);
         if( size > max_size)
         {
            max_type = member;
            max_size = size;
         }
      }
      p = [self _decodeValueOfObjCType:max_type
                                    at:p];
      return( p);
   }

   default :
      [NSException raise:NSInconsistentArchiveException
                  format:@"NSArchiver cannot encode type=\"%s\" (%d)", type, *type];
   }
   return( p);
}

@end


/* BUG #1#
   It's assumed that the allocator for the archiver and the object are the same.
   It's not really a bug, because there are no "zones" here and we don't want
   them.
*/
