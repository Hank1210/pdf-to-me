# Changelog

All notable user-facing changes to PDF to me are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and version numbers follow
[Semantic Versioning](https://semver.org/).

## [Unreleased]

## [1.6.0] - 2027-01-01

### Added

- New menu "to-me Family": opens the other to-me apps on your Mac, also the ones inside Utility to me. If an app is
  missing, "Learn More" opens its page on GitHub in your browser.

## [1.5.2] - 2027-01-01

### Changed

- The window framework now comes from [ToMeKit](https://github.com/Hank1210/to-me-kit), the package shared by the to-me
  apps. Nothing looks or works differently.

## [1.5.1] - 2026-12-31

### Fixed

- The app no longer contains folder paths from the computer it was built on. The features are the same as in 1.5.0.

## [1.5.0] - 2026-12-29

### Changed

- The new window design is now on by default. To go back to the previous design, turn off "New design" in Settings (⌘,);
  it applies to documents that you open afterwards.

## [1.4.1] - 2026-12-28

Pre-release with changes to the preview of the new design.

### Changed

- New design (preview): the start window shows the app icon and the claim, and a button next to the file name closes the
  document.

## [1.4.0] - 2026-12-28

Pre-release with a preview of the new design.

### Added

- Settings (⌘,) with the app language: same as system, German or English. The change takes effect after a restart.
- Preview of a new window design, off by default. Turn it on in Settings; it applies to documents that you open
  afterwards. The toolbar switches between Read, Pages, Annotate and Redact, an inspector (⌃⌘I) shows the options of the
  current task, and a status bar shows pages, zoom, progress and the saved file.

### Changed

- On a Mac set to a language other than German or English, system dialogs in the app are now in English.
- VoiceOver reads names for the buttons that switch the sidebar view.

## [1.3.0] - 2026-12-26

### Added

- Redaction: Edit › Redact, or the tool in the annotation bar, blacks out selected text or a rectangle that you draw.
  In the new file, each page with a redaction is replaced by an image with black areas, so the content under them is
  removed, not just covered. The remaining text of these pages is recognized again and stays searchable. Annotations,
  links and form fields that touch a black area are left out, and so are the title, author and keywords of the file.
- Redact All Matches in the search results redacts every match in the document, by default including the rest of the word.
- Before saving, the app warns you if it finds redacted text elsewhere in the pages you save. It does not find other
  spellings or text that exists only in images, so please check the result yourself.
- Printing a document with redactions prints the redacted pages.

### Changed

- The check before saving now also covers redactions: the areas must be black, and nothing of the original content of
  these pages may be left.

- Search now also finds words that are hyphenated at the end of a line, broken across lines or letter-spaced, first and
  last names below each other or written as "Last, First", and text in form fields.

### Fixed

- The window no longer shrinks and gets stuck at a small height when a search has no results or a PDF has no table of
  contents.
- The list of search results no longer leaves out matches after a new search.

## [1.2.0] - 2026-12-25

### Added

- Annotations: highlight, underline or strike out text, and add notes, text boxes, freehand drawings, rectangles and
  ellipses in six colors. Open the tools with the Annotate toolbar button or View › Annotation Tools. Annotations are
  saved as standard PDF annotations. Your own annotations stay editable when you open the saved file again.
- Comments from other apps: click a comment to read it. You can delete annotations from other apps together with their
  replies, and move, recolor or edit the common kinds. Author and creation date are kept. If editing would lose
  something, such as a fill or text formatting, the app tells you and only offers to delete the annotation.
- Forms: fill in text fields, check boxes, radio buttons and choice lists by clicking them. The fields stay fillable in
  the saved file, and the app tells you if required fields are still empty. Scripts in a form are not run.
- Signatures: Edit › Add Signature…, or the toolbar button, places a drawn signature or a photo of one on the page. The
  paper in a photo becomes transparent. The signature is an image that becomes a fixed part of the page in the saved
  file, not a digital signature with a certificate. It is kept in memory only, until you quit the app.
- The app warns you before you fill in or sign a digitally signed document, because the saved copy no longer has a
  valid digital signature.

### Changed

- The check before saving now also covers annotations, form entries and signatures.

### Fixed

- Forms with fields that appear on several pages can now be saved. Version 1.1.0 refused to save them.
- Forms that use the same field names can now be merged and saved. Version 1.1.0 refused to save them.

## [1.1.0] - 2026-11-19

### Added

- Text recognition for scanned pages: Pages › Recognize Text, or the toolbar button, makes them searchable and lets
  you select their text. Recognition runs on your Mac. Only pages without text are processed, and the recognized
  text is saved as an invisible layer, so the pages look unchanged. Thumbnails mark recognized pages, and the
  recognition can be cancelled.
- File › Save Reduced (⌥⌘S) saves a copy with images reduced to 150 dpi as JPEG (quality 75 %) and reports
  the size before and after. One-bit, masked, CMYK and palette images stay unchanged, and an image is only
  replaced when it gets smaller. Text, links, form fields, bookmarks and recognized text are kept.

### Changed

- Saved files are written more compactly without losing anything: objects are packed into compressed object
  streams, streams are recompressed, and fonts or images that no page uses are left out. Text, links, form fields,
  bookmarks and images stay exactly as they were.

### Fixed

- A page that appears more than once in a document no longer takes over the rotation of its first copy when saved.

### Internal

- The language selection now comes from DocKit, the package shared with Paper to me. No change for users.

## [1.0.0] - 2026-11-18

First public version.

### Read

- Continuous scrolling, zoom and an optional two-page view.
- Search across the whole document, with matches listed by page.
- Table of contents and page thumbnails in the sidebar.
- Printing of the whole document or selected pages.
- Password-protected PDFs: the app asks for the password and never stores it.
- A start window when no document is open: drop a PDF, open a file or pick one of the five most recently used.

### Organize

- Merge PDFs and images by dragging them into the thumbnail sidebar.
- Split a document by page ranges or every N pages. Parts are saved next to the original.
- Rearrange, rotate, delete and extract pages, with undo and redo.
- Insert JPEG, PNG and HEIC images as pages.
- Outlines, internal links and form fields are kept when merging and splitting. Pages are copied with qpdf, not
  redrawn.
- New files from a password-protected source can be protected with a password (AES-256).

### Safe saving

- The original file is never changed, and no file is overwritten.
- Every new file is checked before it is saved: page count, text, links, form fields, outline and structure.
- Unsaved work is restored after a crash.

### Distribution

- Universal app for Apple silicon and Intel, macOS 14 or later.
- Community build: ad hoc signed, not notarized, published as a zip file with a SHA-256 checksum.
- German and English user interface.

[Unreleased]: https://github.com/Hank1210/pdf-to-me/compare/v1.6.0...HEAD
[1.6.0]: https://github.com/Hank1210/pdf-to-me/compare/v1.5.2...v1.6.0
[1.5.2]: https://github.com/Hank1210/pdf-to-me/compare/v1.5.1...v1.5.2
[1.5.1]: https://github.com/Hank1210/pdf-to-me/compare/v1.5.0...v1.5.1
[1.5.0]: https://github.com/Hank1210/pdf-to-me/compare/v1.4.1...v1.5.0
[1.4.1]: https://github.com/Hank1210/pdf-to-me/compare/v1.4.0...v1.4.1
[1.4.0]: https://github.com/Hank1210/pdf-to-me/compare/v1.3.0...v1.4.0
[1.3.0]: https://github.com/Hank1210/pdf-to-me/compare/v1.2.0...v1.3.0
[1.2.0]: https://github.com/Hank1210/pdf-to-me/compare/v1.1.0...v1.2.0
[1.1.0]: https://github.com/Hank1210/pdf-to-me/compare/v1.0.0...v1.1.0
[1.0.0]: https://github.com/Hank1210/pdf-to-me/releases/tag/v1.0.0
