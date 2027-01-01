# PDF to me

<p align="center">
  <img src="https://github.com/Hank1210/pdf-to-me/releases/download/v1.0.0/PDF-to-me-icon.png" width="160" alt="PDF to me app icon">
</p>

<p align="center"><strong>Read. Annotate. Organize.</strong></p>

A native macOS app for everyday work with PDFs. Read documents, rearrange their pages, merge several files into one
or split one into several. Add annotations, fill in forms and place your signature. Make scanned pages searchable and
files smaller. Redact what others should not see.

The app needs no account, no cloud storage and no subscription. Your documents stay on your Mac, and your original
files are never changed.

> **Status:** version 1.6.0 is available on [GitHub Releases](https://github.com/Hank1210/pdf-to-me/releases).

PDF to me is the sister app of [Paper to me](https://github.com/Hank1210/paper-to-me) and
[Pic to me](https://github.com/Hank1210/pic-to-me).

## Features

### Read

- **Start window.** When no document is open, the app shows a start window. Drop a PDF on it, open a file or
  pick a recently used one from the sidebar.

- **Continuous scrolling** with zoom and an optional two-page view.

- **Search** across the whole document, including form fields. Matches are listed by page. The search also finds words
  that are hyphenated at the end of a line, and names written as "Last, First" or below each other.

- **Table of contents and thumbnails.** The sidebar shows the document's outline or a thumbnail for every page.

- **Print** the whole document or selected pages.

- **Password-protected PDFs.** The app asks for the password when you open the file. The password is never stored.

### Organize

- **Merge.** Drag PDFs or images into the thumbnail sidebar, between any two pages. A color marker shows which file
  each page comes from.

- **Split** a document by page ranges or every N pages. Each part is saved next to the original, for example
  `Contract (1–3).pdf` and `Contract (4–9).pdf`.

- **Rearrange pages.** Drag thumbnails to reorder them. Rotate, delete or extract single pages or a selection.

- **Insert images as pages.** JPEG, PNG and HEIC files become pages of their own.

- **Structure is kept.** Merging and splitting copy pages as they are. Outlines, links and form fields survive.

### Text recognition and smaller files

- **Text recognition.** Pages › Recognize Text, or the toolbar button, makes scanned pages searchable and lets you
  select and copy their text in other apps. Recognition runs on your Mac with Apple's Vision framework. Only pages
  without text are processed. When you save, the text is added as an invisible layer; the page looks the same as
  before.

- **Compact saving.** Every saved file is written compactly without losing anything. Text, links, form fields,
  bookmarks and images stay exactly as they are.

- **Save Reduced.** File › Save Reduced (⌥⌘S) also reduces images to 150 dpi and stores them as JPEG. This helps
  most with scans and photos. The app tells you the size before and after. Black-and-white scans and images that
  would not get smaller stay unchanged.

### Annotate

- **Highlight and comment.** Highlight, underline or strike out text, and add notes, text boxes, freehand drawings,
  rectangles and ellipses. Choose Annotate in the toolbar or View › Annotation Tools to open the tools. Other PDF apps show your
  annotations too, and you can still edit them after you open the saved file again.

- **Comments from other apps.** Click a comment to read it. You can delete annotations from other apps together with
  their replies, and edit the common kinds. If editing would lose something, such as text formatting, the app tells
  you why and only offers to delete the annotation.

- **Fill in forms.** Click a field to fill it in: text fields, check boxes, radio buttons and choice lists. The form
  stays fillable in the saved file. Scripts in a form are not run, so automatic calculations and checks do not happen.

- **Sign.** Edit › Add Signature… places a drawn signature or a photo of one on the page. The paper in a photo becomes
  transparent. Click a placed signature to remove it again; in the saved file it is a fixed part of the page. It is an
  image, not a digital signature with a certificate.

- **Digitally signed documents.** The app warns you before you fill them in or sign them, because the saved copy no
  longer has a valid digital signature.

### Redact

- **Redact text and areas.** Redact in the toolbar, or Edit › Redact, blacks out selected text or a
  rectangle that you draw. Until you save, you can undo it or click a black area to remove it.

- **Redact All Matches.** Search for a word or name and redact every match at once, by default including the rest of the
  word. On scanned pages with recognized text, the app looks for the place in the image itself.

- **The content is removed, not covered.** In the new file, each page with a redaction is an image with black areas; its
  remaining text is recognized again so that it can be searched. Other pages stay as they are. Annotations, links and
  form fields that touch a black area are left out, and so are the title, author and keywords of the file. The new file
  is named, for example, `Contract (redacted).pdf`.

- **Please check the result yourself.** Before saving, the app warns you if it finds redacted text elsewhere in the pages
  you save. It does not find other spellings or text that exists only in images. On scans, check that every place is
  completely covered. Your original still contains everything, so only share the new file.

### Safe saving

- **Your original is never changed.** Saving always creates a new file, such as `Contract (edited).pdf`.

- **Nothing is overwritten.** If a name is taken, the app adds a number: `Contract (edited) 2.pdf`.

- **Every file is checked before it is saved.** The app reopens the new file and verifies the page count, the text,
  the links and your changes. If the check fails, the file is not saved and you see why.

- **Unsaved work survives a crash.** After a restart the app restores your changes, except signatures, which it never
  stores on disk; it tells you which pages to sign again. If a source file can no longer be found or was changed in the
  meantime, it tells you.

### Languages

German and English user interface. From version 1.4.0 on, you can choose the language in Settings (⌘,).

### New design

From version 1.5.0 on, the app uses a new window design. The toolbar switches between Read, Pages, Annotate and Redact, an
inspector on the right shows the options of the current task, and a status bar shows pages, zoom and progress. To go back
to the previous design for now, turn off "New design" in Settings; it applies to documents that you open afterwards.
Feedback is welcome as a [GitHub issue](https://github.com/Hank1210/pdf-to-me/issues).

## Roadmap

Planned next, roughly in this order:

1. Editing existing text and replacing images in a limited way; version history
2. Optional AI help: split suggestions, file names, questions about a document

## What PDF to me does not do

PDF to me covers everyday tasks. For these you still need a specialized tool such as Adobe Acrobat:

- digital signatures with certificates and time stamps
- XFA forms, and forms that depend on scripts
- PDF/A conformance checks
- converting PDFs to Word or other Office formats
- editing paragraphs with text reflow

## Requirements

- A Mac with macOS 14 or later. The app runs natively on Apple silicon and Intel.

## Installation

PDF to me is only available as a free community build. It is not notarized by Apple and not available in the App
Store.

1. Download `PDF-to-me-<version>-Community-macOS.zip` and the matching `.sha256` file from
   [GitHub Releases](https://github.com/Hank1210/pdf-to-me/releases).
2. Check the download in Terminal, in the folder that contains both files:

   ```sh
   shasum -a 256 -c PDF-to-me-<version>-Community-macOS.zip.sha256
   ```

   Terminal must report `OK`. Do not install the app if the check fails.
3. Unpack the zip and move "PDF to me" into Applications.
4. Open the app. macOS blocks it the first time; see [If macOS does not open the app](#if-macos-does-not-open-the-app).

### If macOS does not open the app

The first time you open the app, macOS usually shows this message:

> Apple could not verify "PDF to me" is free of malware that may harm your Mac or compromise your privacy.

This does not mean that malware was found. Apple has not checked the app because it is not notarized. To open it anyway:

1. Click "Done" in the message, not "Move to Trash".
2. Open System Settings → Privacy & Security and scroll down to "Security".
3. Next to the note about "PDF to me", click "Open Anyway" and confirm with your password or Touch ID.
4. If the message appears again, click "Open Anyway" there.

German instructions / Deutsche Anleitung: [COMMUNITY_INSTALLATION.md](COMMUNITY_INSTALLATION.md#wenn-macos-die-app-nicht-öffnet).

macOS may ask again after an update. The app's data is kept.

Step-by-step instructions, including updating and uninstalling, are in
[COMMUNITY_INSTALLATION_EN.md](COMMUNITY_INSTALLATION_EN.md) (German: [COMMUNITY_INSTALLATION.md](COMMUNITY_INSTALLATION.md)).

You can also build the app yourself (see [Building from source](#building-from-source)).

There is no automatic updater. New versions are published on GitHub Releases; changes are listed in
[CHANGELOG.md](CHANGELOG.md).

## Privacy and security

- **No network connections.** The app does not connect to the internet.

- **Text recognition on your Mac.** Recognized text stays in memory until you save and is written only into the
  new file.

- **No copies of your documents.** The data for crash recovery contains references to your files and the list of
  your changes, not the content of your documents. Your changes include the text of notes and what you fill into forms.
  Only your user account can read this data, and it is deleted when you save or close the document.

- **Signatures** are kept in memory only, until you quit the app.

- **Passwords** for protected PDFs are kept in memory only and never written to disk.

- **Diagnostic log.** The log at `~/Library/Logs/PDF-to-me/pdf-to-me.log` records what the app does and which
  errors occur. It never records document content, file names or passwords.

Details are in [PRIVACY.md](PRIVACY.md).

## Troubleshooting

- **"PDF to me" cannot be opened.** The app is not notarized. See
  [If macOS does not open the app](#if-macos-does-not-open-the-app).

- **A PDF cannot be opened.** The file may be damaged. The app shows the reason. Try opening it in Preview; if
  Preview cannot open it either, the file itself is the problem.

- **A file could not be saved.** The check after saving failed. Your original is unchanged. The message shows what
  went wrong.

- **A source file is missing after a restart.** It was moved, renamed or deleted while your work was unsaved. Put
  it back or remove its pages from the document.

## Building from source

The project is a Swift package without an Xcode project. It uses Swift, SwiftUI and AppKit. The only third-party
components are qpdf and libjpeg-turbo (see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)). Code shared with the
other to-me apps lives in two separate Swift packages under the MIT license: [DocKit](https://github.com/Hank1210/doc-kit)
(text recognition, also used by Paper to me) and [ToMeKit](https://github.com/Hank1210/to-me-kit) (window framework). The
Swift Package Manager downloads them during the first build.
`Scripts/fetch-qpdf.sh` downloads the source code of qpdf and libjpeg-turbo once, checks it against pinned SHA-256 checksums and builds
static libraries into `Vendor/`, which is not part of the repository. This first build needs an internet connection
and [CMake](https://cmake.org) (`brew install cmake`).

```sh
./Scripts/fetch-qpdf.sh    # once: builds qpdf and libjpeg-turbo into Vendor/
swift test                 # unit tests
./build-app.sh             # builds "build/PDF to me.app" (universal, ad hoc signature)
```

`./Scripts/make-release.sh` runs the tests, builds the app and creates the release zip file with its `.sha256` file
in `build/`.

| Path | Contents |
| --- | --- |
| `Sources/PDFToMeCore/` | All logic, covered by tests: document model, page operations, saving and checks |
| `Sources/QPDFKit/` | C interface to qpdf |
| `Scripts/fetch-qpdf.sh` | Downloads, verifies and builds qpdf and libjpeg-turbo |
| `Scripts/make-icon.swift` | Draws the app icon during the build |
| `Scripts/make-release.sh` | Creates the release zip file and its checksum |
| `Sources/PDFToMeApp/` | User interface, kept thin |
| `Tests/PDFToMeCoreTests/` | Tests, including a corpus of test PDFs |

The test PDFs are generated for testing or come with a free license. Their sources are listed in
`Tests/Corpus/SOURCES.md`.

## Contributing

Issues and pull requests are welcome, especially:

- PDFs that the app handles badly. Please describe the problem or attach a file you are allowed to share. Never
  attach personal documents.

- translations.

Please keep the logic in `PDFToMeCore` with tests, and keep the user interface thin.

## License

[MIT](LICENSE). Third-party components are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
