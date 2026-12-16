## 0.32.0





* Add short descriptions for MulleObjCArchiverFoundation, MulleObjCBundleFoundation, MulleObjCCalendarFoundation and MulleObjCOSFoundation in the README constituent table
* Describe MulleFoundationBase in the requirements table
* Correct the MulleObjCOSFoundation umbrella documentation to show platform layers are selected by conditional guards and the BSD/FreeBSD/Darwin/Linux layers are pulled in transitively
* Add matching `description` entries to `cola/properties.plist`



feature: let MulleObjCOSFoundation import every platform backend

* `#import `<MulleObjCOSFoundation/MulleObjCOSFoundation.h>`` now pulls in the POSIX, BSD, FreeBSD, Darwin, Linux and Windows platform libraries unconditionally, so a single import exposes the complete OS API without per-platform `#if` guards
* the FreeBSD and Darwin backends no longer depend on `MulleObjCPosixFoundation` directly — their POSIX behaviour is reached through `MulleObjCBSDFoundation`





* document `MulleObjCBundleFoundation`, the string-free `MulleBundle` locator/loader and the STORED-only `MulleZipArchive` reader
* `NSBundle` now subclasses `MulleBundle`, inheriting the `…UTF8String` resource/loader core and `-isLoaded`
* document the `MulleBundle( Data)` category that serves bundle resources as `NSData` (zero copy from a mapped zip/embedded archive)
* document `NSTask -isNewSession` / `-setNewSession:` for leading a new session on POSIX and launching through ``new_session``
* document `MulleObjCUnarchiver` class-level class-name substitution and the decoded-data sharing/replacement methods
* document the Windows `mulle-windows-poll.h` poll emulation


feature: add MulleObjCBundleFoundation component

* MulleFoundation now ships the MulleObjCBundleFoundation component for finding resources, loading libraries and reading embedded zip assets
* the component is amalgamated and listed alongside the existing Foundation components


feature: add string-free MulleBundle with zip and embedded-archive support

* new `MulleBundle` class: an NSString-free (UTF-8 `char *`) bundle that locates
  resources and loads shared libraries, for size-sensitive/game contexts
* `MulleZipArchive` reads STORED zip entries from a mapped file or an archive
  appended to the running executable; `+embeddedBundle` serves them zero-copy
  out of the mapped archive
* `NSBundle` is now a `MulleBundle` subclass and gains `MulleBundle(Data)`
  `NSData` resource accessors (`-dataForResource:ofType:[inDirectory:]`)
* `MulleObjCUnarchiver` supports class-level class-name substitutions
  (`+decodeClassName:asClassName:`) shared across all subclasses, and completes
  objects lazily so cyclic and self references are resolved on reference
* `NSTask` gains `-newSession`, making the child lead a session and (POSIX)
  acquire the controlling terminal for shell job control
* Windows run loop input now waits via the new ``mulle_windows_poll()`,` handling
  sockets, pipes and console handles instead of `WaitForMultipleObjects` alone


## 0.31.0

Various small improvements
