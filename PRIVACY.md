# Privacy

PDF to me works entirely on your Mac. It has no account, no analytics, no advertising, no telemetry and no server
operated by the developers.

## No network connections

The app does not connect to the internet. It does not check for updates, does not send crash reports and does not
load anything from the web. Links in a PDF are opened by your default browser only when you click them.

The "to-me Family" menu looks for the other to-me apps only on your Mac. If one is missing, "Learn More" opens its page on
GitHub in your default browser, and only when you click it.

## Your documents

- **The original is never changed.** Saving always creates a new file next to the original or in the folder you
  choose.
- **No copies of your documents.** The app does not keep copies of your documents anywhere else.
- **Failed checks.** If a new file fails the check before saving, it is not placed in the destination folder. It can
  remain in a temporary folder of macOS for diagnosis, which macOS cleans up automatically. If the file would contain
  pages from a password-protected PDF without a password, or if you redacted something, it is deleted immediately.

## Text recognition

Text recognition runs on your Mac with Apple's Vision framework; nothing is sent anywhere. The recognized text is
kept in memory only while the document is open and is written only into the new file when you save. It is not
stored in the crash recovery data or in the log. After a crash, the marked pages are recognized again. "Redact All
Matches" uses the same recognition on your Mac to find the exact place of a word on scanned pages.

## Annotations

The text of notes and text boxes is part of your changes. While a document has unsaved changes, it is stored in the
crash recovery data so that it is not lost after a crash. This also applies to annotations that PDF to me wrote into
a file earlier and that you open again. If you edit a comment from another app, its text, author and dates are stored
there as well. None of this is ever written to the log.

When you save, annotations become part of the new file. Anyone who receives the file can read them, including the
text of notes. PDF to me does not add your name to annotations. If you edit a comment from another app, its author and
creation date stay in the file and the time of your edit is added. PDF to me also stores the details of its own
annotations in the file, so that you can edit them again later.

## Forms

What you fill in is part of your changes. While a document has unsaved changes, the values are stored in the crash
recovery data. They are never written to the log. When you save, they become part of the new file, and anyone who
receives the file can read them. PDF to me does not run scripts in a form and does not send forms anywhere.

## Signatures

A signature that you draw or load from an image is kept in memory only, until you quit the app, so that you can use it
again. It is never written to the crash recovery data, the log or the settings. The crash recovery data only contains
where on a page a signature was. After a crash, the app tells you which pages you have to sign again.

When you save, the signature becomes a fixed part of the page in the new file. Anyone who receives the file can see it
and could copy the image. It is not a digital signature with a certificate.

## Redaction

Each page with a redaction is replaced by an image with black areas in the new file, and its text is recognized again
from that image. The content under the black areas is not in the new file, and neither are the title, author and
keywords of the original. Before the file is placed in the destination folder, the app checks that the areas are black
and that nothing of the original content of these pages is left.

- **Your original still contains everything.** Only share the new file.
- **Check the result yourself.** The app only redacts what you mark. Before saving, it warns you if it finds the
  redacted text elsewhere in the pages you save, but it cannot find other spellings or text in images it did not
  recognize.
- The crash recovery data contains only the position of redactions, never the text under them. Because it refers to
  your original, the original is needed to continue.
- Printing uses the redacted pages. For this, the app creates a temporary file and deletes it right away. macOS and
  your printer may keep print jobs.

## Passwords

Passwords for protected PDFs are kept in memory only while the document is open. They are never written to disk, not
in the crash recovery data, the log or the macOS Keychain.

## Data stored on your Mac

| What | Where | Contents |
| --- | --- | --- |
| Crash recovery | `~/Library/Application Support/PDF to me/Sessions/` | One file per document with unsaved changes: references to the source files (file name, a macOS bookmark, a checksum and the page count) and the list of your changes, including your annotations with their text and, for edited comments from other apps, author and dates, the values you filled into form fields, and the position of signatures and redactions. No pages or other content of the source files, no images of signatures and no passwords. Readable only by your user account. Deleted when you save or close the document. |
| Diagnostic log | `~/Library/Logs/PDF-to-me/pdf-to-me.log` | What the app does and which errors occur, with technical IDs, page counts and timings. No document content, no file names and no passwords. At most about 4 MB, older entries are deleted automatically. Readable only by your user account. |
| Settings | managed by macOS | Whether a one-time message was already shown, the language and design you chose, and the layout of windows and toolbar. No document content. |
| Recent documents and open windows | managed by macOS | macOS keeps the list in "Open Recent" and in the start window, and reopens documents that were open when you quit the app, as for any document-based app. |

You can delete these files at any time. If you delete the crash recovery folder, unsaved changes are lost.

## Sharing a log

If you report a problem, you can attach the diagnostic log. It is designed to contain no document content, but
please look at it before you share it.

Never attach personal documents to a public issue.
