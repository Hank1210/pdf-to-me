// C-Schnittstelle zu qpdf (C++). Swift ruft nur diese Funktionen auf; qpdf selbst bleibt dahinter verborgen.
//
// Ein Composer setzt aus Seiten mehrerer Quell-PDFs eine neue PDF zusammen, strukturell (Seiten werden kopiert, nicht
// neu gezeichnet). Er erhält Text, Anmerkungen, interne Links, das Inhaltsverzeichnis und Formularfelder und kann die
// neue Datei mit einem Passwort schützen. Ein Composer ist nicht threadsicher; der Swift-Wrapper sperrt.
#ifndef QPDFKIT_H
#define QPDFKIT_H

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Version der eingebauten qpdf-Bibliothek, z. B. "12.4.2".
const char *qpdfkit_version(void);

/// Ergebnis einer Funktion. Bei einem Fehler steht eine (englische) Beschreibung in `error`.
typedef enum {
    QK_OK = 0,
    QK_WRONG_PASSWORD = 1,
    QK_DAMAGED = 2,
    QK_FAILED = 3,
} QKStatus;

typedef struct QKComposer QKComposer;

QKComposer *qk_composer_new(void);
void qk_composer_free(QKComposer *composer);

/// Fügt eine Quelle aus dem Speicher hinzu; die Bytes werden kopiert. `password` darf NULL sein. `title` ist der
/// Name für das Inhaltsverzeichnis, wenn mehrere Quellen eines haben. Schreibt den Index der Quelle nach `index`.
QKStatus qk_add_source(QKComposer *composer, const void *bytes, size_t length, const char *password,
                       const char *title, int *index, char *error, size_t error_length);

/// Seitenzahl einer hinzugefügten Quelle.
int qk_source_page_count(QKComposer *composer, int source);

/// Hängt Seite `page_index` (ab 0) der Quelle `source` an, gedreht um `rotation` Grad im Uhrzeigersinn (Vielfaches
/// von 90). Dieselbe Seite darf mehrfach vorkommen.
void qk_add_page(QKComposer *composer, int source, int page_index, int rotation);

/// Fügt eine Überlagerung hinzu: eine PDF, deren erste Seite über Seiten gelegt werden kann (z. B. eine
/// unsichtbare Textebene). Die Bytes werden kopiert. Schreibt den Index der Überlagerung nach `index`.
QKStatus qk_add_overlay(QKComposer *composer, const void *bytes, size_t length, int *index, char *error,
                        size_t error_length);

/// Wie `qk_add_page`, legt aber die Überlagerung `overlay` über die Seite: eingepasst in den sichtbaren Ausschnitt
/// (CropBox) und so, dass sie zur Seite steht, wie die Quelle sie anzeigt (eigenes /Rotate). Die zusätzliche
/// Drehung `rotation` dreht Seite und Überlagerung gemeinsam. Der Inhalt der Seite bleibt unverändert.
void qk_add_page_with_overlay(QKComposer *composer, int source, int page_index, int rotation, int overlay);

/// Legt die Überlagerung `overlay` an einer festen Stelle über die zuletzt hinzugefügte Seite, über alles bisherige.
/// `matrix` (6 Werte: a b c d e f) bildet ihre Koordinaten auf die der ungedrehten Seite ab.
void qk_place_overlay_on_last_page(QKComposer *composer, int overlay, const double *matrix);

/// Schwärzen: Von der zuletzt hinzugefügten Seite bleiben nur Größe, Drehung und Anmerkungen. Inhalt, Ressourcen und alles
/// andere (Metadaten, Miniatur, Struktur …) entfallen; zu sehen ist danach nur, was als Überlagerung dazukommt.
void qk_clear_last_page(QKComposer *composer);

/// Übernimmt keine Metadaten (Titel, Autor, Thema, Stichwörter) aus der ersten Quelle.
void qk_omit_metadata(QKComposer *composer);

/// Sucht in der Datei `path` nach Inhalt der mit `qk_clear_last_page` geleerten Seiten: Inhaltsströme, Bilder und
/// Formular-XObjects, verglichen nach ihren dekodierten Daten. Was auch auf einer nicht geleerten Seite oder in einer
/// Anmerkung steht, zählt nicht. Schreibt die Zahl der Funde nach `found`.
QKStatus qk_find_cleared_content(QKComposer *composer, const char *path, const char *password, int *found, char *error,
                                 size_t error_length);

/// Fügt eine Anmerkung hinzu: `dictionary` ist ihr Wörterbuch in PDF-Schreibweise (ohne /AP und /P), `appearance`
/// eine PDF, deren erste Seite (MediaBox = Größe von /Rect) das Erscheinungsbild ist. Beides wird kopiert und
/// geprüft. Schreibt den Index der Anmerkung nach `index`.
QKStatus qk_add_annotation(QKComposer *composer, const char *dictionary, const void *appearance, size_t length,
                           int *index, char *error, size_t error_length);

/// Hängt die Anmerkung `annotation` an die zuletzt hinzugefügte Seite. Jede Anmerkung gehört zu genau einer Seite.
/// Vorhandene Anmerkungen der Seite bleiben; die neuen kommen danach (liegen also oben). `replaces` ist die Position
/// in /Annots der Quellseite, die sie ersetzt, sonst -1: Antworten darauf zeigen dann auf die neue Anmerkung. Die
/// ersetzte muss zusätzlich mit `qk_drop_annotation_of_last_page` weggelassen werden.
void qk_annotate_last_page(QKComposer *composer, int annotation, int replaces);

/// Lässt auf der zuletzt hinzugefügten Seite die Anmerkung an Position `index` von `/Annots` der Quellseite weg.
void qk_drop_annotation_of_last_page(QKComposer *composer, int index);

// Formularfelder. Ein Feld wird über eines seiner Widgets angesprochen: Position `index` in /Annots der Quellseite
// `page` (ab 0). Geändert wird nur die Kopie der Quelle im Speicher, vor `qk_write`; alle Seiten des Felds bekommen
// den Wert.

/// Setzt den Wert eines Text- oder Auswahlfelds (UTF-8). `as_array` ≠ 0 schreibt eine Liste (Mehrfachauswahl).
QKStatus qk_set_field_text(QKComposer *composer, int source, int page, int index, const char *const *values,
                           int count, int as_array, char *error, size_t error_length);

/// Schaltet ein Kästchen oder Optionsfeld an oder aus und setzt den Wert des Felds entsprechend. Bei mehreren Widgets
/// zuerst alle ausgeschalteten, dann die eingeschalteten aufrufen: Der letzte Aufruf bestimmt den Wert.
QKStatus qk_set_button(QKComposer *composer, int source, int page, int index, int on, char *error,
                       size_t error_length);

/// Ersetzt das Erscheinungsbild eines Widgets durch die erste Seite einer PDF (MediaBox = Größe von /Rect). Mit
/// `button` ≠ 0 wird sie das Bild für den Zustand „an“ (`/Yes`); „aus“ zeigt dann nichts.
QKStatus qk_set_widget_appearance(QKComposer *composer, int source, int page, int index, const void *appearance,
                                  size_t length, int button, char *error, size_t error_length);

/// Schreibt eine Quelle mit den gesetzten Werten unverschlüsselt in den Speicher (für die Vorschau). `*bytes` ist mit
/// `malloc` angelegt und gehört dem Aufrufer.
QKStatus qk_copy_source(QKComposer *composer, int source, void **bytes, size_t *length, char *error,
                        size_t error_length);

/// Eckdaten eines Bildes (Image-XObject) für die Entscheidung, ob es verkleinert wird.
typedef struct {
    int width;
    int height;
    /// 1 bei Grau (DeviceGray, CalGray, ICCBased mit N 1), 3 bei RGB (DeviceRGB, CalRGB, ICCBased mit N 3),
    /// 0 bei allen anderen Farbräumen (CMYK, Farbpalette, Lab, Sonderfarben …).
    int components;
    int bits_per_component;
    /// Das Bild hat eine Maske (/SMask, /Mask) oder ist selbst eine (/ImageMask).
    int has_mask;
    /// Das Bild hat eigene /Decode-Werte.
    int has_decode;
    /// Längere Seite der größten Seite (MediaBox, in Punkt), auf der das Bild vorkommt.
    double page_long_side;
} QKImageInfo;

/// Entscheidet, ob ein Bild verkleinert wird: 1 und die Zielgröße in `width`/`height`, sonst 0.
typedef int (*QKImageTarget)(void *context, const QKImageInfo *info, int *width, int *height);

/// Verkleinert die dekodierten Pixel (8 Bit je Komponente, `info->components` Komponenten, zeilenweise) auf
/// `width` × `height` und kodiert sie als JPEG. 1 bei Erfolg; `*jpeg` ist dann mit `malloc` angelegt und wird von
/// der Brücke freigegeben.
typedef int (*QKImageEncode)(void *context, const QKImageInfo *info, const unsigned char *pixels, size_t length,
                             int width, int height, unsigned char **jpeg, size_t *jpeg_length);

/// Verkleinert beim Schreiben die Bilder der Seiten: Für jedes Bild (auch in Formular-XObjects, jedes nur einmal)
/// fragt die Brücke `target`; ersetzt wird es nur, wenn das JPEG aus `encode` kleiner ist als die bisherigen Daten.
/// Bilder, die sich nicht dekodieren lassen, bleiben unverändert.
void qk_set_image_reducer(QKComposer *composer, QKImageTarget target, QKImageEncode encode, void *context);

/// Setzt die Seiten zusammen und schreibt die neue Datei nach `path`. `password` (darf NULL sein) schützt sie mit
/// AES-256. Die Metadaten (Titel, Autor, Thema, Stichwörter) kommen aus der ersten Quelle, als Ersteller steht
/// `creator`. Mit `compact` ≠ 0 wird die Datei verlustfrei kompakter geschrieben: Objekt-Streams, alle Flate-Streams
/// mit höchster Stufe neu komprimiert, unbenutzte Seitenressourcen entfernt. Inhalte bleiben unverändert.
QKStatus qk_write(QKComposer *composer, const char *path, const char *password, const char *creator, int compact,
                  char *error, size_t error_length);

/// Prüft eine PDF-Datei wie `qpdf --check`: öffnen (mit `password`, darf NULL sein), alle Objekte lesen und alle
/// Datenströme dekodieren. Schreibt die Seitenzahl nach `page_count` und die Zahl der Warnungen nach `warnings`.
QKStatus qk_check(const char *path, const char *password, int *page_count, int *warnings, char *error,
                  size_t error_length);

#ifdef __cplusplus
}
#endif

#endif
