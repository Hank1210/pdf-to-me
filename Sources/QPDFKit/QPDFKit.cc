// Umsetzung der C-Schnittstelle aus QPDFKit.h mit qpdf.

#include "QPDFKit.h"

#if !__has_include(<qpdf/QPDF.hh>)
#error "qpdf fehlt. Bitte zuerst ./Scripts/fetch-qpdf.sh ausführen (baut qpdf und libjpeg-turbo nach Vendor/qpdf)."
#endif

#include <qpdf/QPDF.hh>
#include <qpdf/QPDFAcroFormDocumentHelper.hh>
#include <qpdf/QPDFExc.hh>
#include <qpdf/QPDFOutlineDocumentHelper.hh>
#include <qpdf/QPDFPageDocumentHelper.hh>
#include <qpdf/QPDFPageObjectHelper.hh>
#include <qpdf/QPDFWriter.hh>
#include <qpdf/QUtil.hh>
#include <qpdf/Pl_Discard.hh>
#include <qpdf/Pl_Flate.hh>

#include <algorithm>
#include <array>
#include <cstdlib>
#include <cstring>
#include <functional>
#include <map>
#include <memory>
#include <set>
#include <string>
#include <vector>

namespace {

struct Source {
    std::string bytes;   // muss leben, solange die QPDF-Instanz liest
    std::shared_ptr<QPDF> pdf;
    std::vector<QPDFPageObjectHelper> pages;
    std::unique_ptr<QPDFAcroFormDocumentHelper> forms;
    std::unique_ptr<QPDFOutlineDocumentHelper> outlines;
    std::string title;
    std::vector<std::shared_ptr<QPDF>> appearances;   // Erscheinungsbilder von Formularfeldern, siehe qk_set_widget_…
    std::vector<std::unique_ptr<std::string>> appearanceBytes;
};

struct PageSpec {
    int source;
    int index;
    int rotation;
    int overlay = -1;   // Index in QKComposer::overlays, -1 = keine
    std::vector<std::pair<int, int>> annotations;   // Index in QKComposer::annotations und die Position in /Annots
                                                    // der Quellseite, die sie ersetzt (-1 = keine)
    std::vector<std::pair<int, std::array<double, 6>>> placements;   // Überlagerungen an einer festen Stelle
    std::vector<int> drop;          // Positionen in /Annots der Quellseite, die nicht übernommen werden
    bool clear = false;             // Inhalt und alles Übrige entfernen (Schwärzen)
};

struct Overlay {
    std::string bytes;   // muss leben, solange die QPDF-Instanz liest
    std::shared_ptr<QPDF> pdf;
};

struct Annotation {
    QPDFObjectHandle dictionary;   // direkt, ohne Besitzer; wird beim Schreiben in die neue Datei übernommen
    Overlay appearance;            // erste Seite = Erscheinungsbild
};

struct OutlineItem {
    std::string title;
    QPDFObjectHandle destination;   // uninitialisiert = Überschrift ohne Ziel
    int count = 0;                  // Vorzeichen wie in der Quelle: > 0 aufgeklappt
    std::vector<OutlineItem> kids;
};

void copyMessage(const std::string &message, char *error, size_t length) {
    if (!error || length == 0) return;
    std::strncpy(error, message.c_str(), length - 1);
    error[length - 1] = 0;
}

QKStatus fail(const std::exception &exception, char *error, size_t length) {
    copyMessage(exception.what(), error, length);
    if (auto qpdf = dynamic_cast<const QPDFExc *>(&exception)) {
        if (qpdf->getErrorCode() == qpdf_e_password) return QK_WRONG_PASSWORD;
        if (qpdf->getErrorCode() == qpdf_e_damaged_pdf) return QK_DAMAGED;
    }
    return QK_FAILED;
}

/// Ziel eines Links: `/Dest` oder `/A << /S /GoTo /D … >>`. Uninitialisiert, wenn es kein internes Ziel ist.
QPDFObjectHandle linkDestination(QPDFObjectHandle annotation) {
    if (annotation.hasKey("/Dest")) return annotation.getKey("/Dest");
    auto action = annotation.getKey("/A");
    if (action.isDictionary() && action.getKey("/S").isNameAndEquals("/GoTo")) return action.getKey("/D");
    return {};
}

void setLinkDestination(QPDFObjectHandle annotation, QPDFObjectHandle destination) {
    annotation.removeKey("/A");
    annotation.replaceKey("/Dest", destination);
}

/// Stellt die Anmerkungen einer kopierten Seite zusammen: die der Quelle ohne die weggelassenen, dann die eigenen.
///
/// Beziehungen (/IRT, /Popup, /Parent eines Popups) werden dabei nach der Quellseite neu gesetzt: Beim Kopieren
/// legt qpdf neue Anmerkungen an, deren Verweise sonst auf verwaiste Zweitkopien zeigen. Verweise auf eine ersetzte
/// Anmerkung zeigen auf ihren Ersatz, solche auf eine weggelassene entfallen. Läuft nach fixCopiedAnnotations, das
/// /Annots der Kopie in der Reihenfolge der Quelle neu anlegt.
void composeAnnotations(QPDF &out, QPDFObjectHandle page, QPDFObjectHandle original, PageSpec const &spec,
                        std::vector<std::unique_ptr<Annotation>> const &own) {
    std::vector<QPDFObjectHandle> items, sources;
    auto annotations = page.getKey("/Annots");
    auto sourceAnnotations = original.getKey("/Annots");
    if (annotations.isArray()) items = annotations.getArrayAsVector();
    if (sourceAnnotations.isArray()) sources = sourceAnnotations.getArrayAsVector();
    bool aligned = items.size() == sources.size();
    // Passt die Anzahl nicht, lieber nicht schreiben als eine Anmerkung doppelt oder eine falsche weglassen.
    if (!aligned && !spec.drop.empty()) throw std::runtime_error("annotations of a source page do not match");

    std::set<int> drop(spec.drop.begin(), spec.drop.end());
    std::vector<QPDFObjectHandle> result;
    for (size_t i = 0; i < items.size(); ++i) {
        if (drop.count(int(i)) == 0) result.push_back(items[i]);
    }
    // Eigene Anmerkungen: Koordinaten im Raum der Seite, unabhängig von /Rotate.
    std::map<int, QPDFObjectHandle> replacements;
    for (auto &[index, replaces] : spec.annotations) {
        auto &source = *own[size_t(index)];
        auto apPage = QPDFPageDocumentHelper(*source.appearance.pdf).getAllPages().front();
        auto form = out.copyForeignObject(apPage.getFormXObjectForPage(true));
        auto annotation = out.makeIndirectObject(source.dictionary.shallowCopy());
        annotation.replaceKey("/AP", QPDFObjectHandle::newDictionary({{"/N", form}}));
        annotation.replaceKey("/P", page);
        result.push_back(annotation);
        if (replaces >= 0) replacements.emplace(replaces, annotation);
    }

    if (aligned) {
        std::map<QPDFObjGen, int> positions;
        for (size_t i = 0; i < sources.size(); ++i) {
            if (sources[i].isIndirect()) positions.emplace(sources[i].getObjGen(), int(i));
        }
        for (size_t i = 0; i < sources.size(); ++i) {
            if (!sources[i].isDictionary() || !items[i].isDictionary()) continue;
            bool dropped = drop.count(int(i)) != 0;
            auto replacement = replacements.find(int(i));
            if (dropped && replacement == replacements.end()) continue;
            auto annotation = dropped ? replacement->second : items[i];
            for (std::string key : {"/IRT", "/Popup", "/Parent"}) {
                // Der Ersatz übernimmt nur, worauf die Anmerkung antwortet. /Parent ist bei Formularfeldern etwas
                // anderes als bei Popups.
                if (dropped && key != "/IRT") continue;
                if (key == "/Parent" && !sources[i].getKey("/Subtype").isNameAndEquals("/Popup")) continue;
                auto value = sources[i].getKey(key);
                if (!value.isIndirect()) continue;
                auto position = positions.find(value.getObjGen());
                if (position == positions.end()) continue;
                int target = position->second;
                QPDFObjectHandle handle;
                if (drop.count(target) == 0) {
                    handle = items[size_t(target)];
                } else if (replacements.count(target) != 0) {
                    handle = replacements.at(target);
                }
                if (handle && handle.isIndirect()) {
                    annotation.replaceKey(key, handle);
                    auto type = sources[i].getKey("/RT");
                    if (dropped && type.isName()) annotation.replaceKey("/RT", QPDFObjectHandle::newName(type.getName()));
                } else {
                    annotation.removeKey(key);
                    if (key == "/IRT") annotation.removeKey("/RT");
                }
            }
        }
    }
    // Die Liste wird neu angelegt statt verändert, damit eine mit anderen Seiten geteilte Liste unberührt bleibt.
    if (!spec.drop.empty() || !spec.annotations.empty()) {
        page.replaceKey("/Annots", QPDFObjectHandle::newArray(result));
    }
}

}  // namespace

struct QKComposer {
    std::vector<std::unique_ptr<Source>> sources;
    std::vector<std::unique_ptr<Overlay>> overlays;
    std::vector<std::unique_ptr<Annotation>> annotations;
    std::vector<PageSpec> pages;
    bool omitMetadata = false;
    QKImageTarget imageTarget = nullptr;
    QKImageEncode imageEncode = nullptr;
    void *imageContext = nullptr;
};

namespace {

/// Legt ein Formular-XObject über `page`; `place` liefert zu seinem Namen die Anweisungen. Ändert nie Objekte, die
/// andere Seiten mitbenutzen könnten: Ressourcen und Inhaltsliste bekommen eigene Kopien.
void appendForm(QPDFObjectHandle page, QPDFObjectHandle form,
                const std::function<std::string(const std::string &)> &place) {
    auto resources = page.getKey("/Resources");
    resources = resources.isDictionary() ? resources.shallowCopy() : QPDFObjectHandle::newDictionary();
    auto xobjects = resources.getKey("/XObject");
    xobjects = xobjects.isDictionary() ? xobjects.shallowCopy() : QPDFObjectHandle::newDictionary();
    int suffix = 0;
    std::string name = resources.getUniqueResourceName("/Fx", suffix);
    xobjects.replaceKey(name, form);
    resources.replaceKey("/XObject", xobjects);
    page.replaceKey("/Resources", resources);

    std::string placed = place(name);

    // Bisherigen Inhalt einklammern (q … Q), damit ein offener Grafikzustand die Überlagerung nicht verschiebt.
    auto &pdf = page.getQPDF();
    std::vector<QPDFObjectHandle> contents{pdf.newStream("q\n")};
    auto old = page.getKey("/Contents");
    if (old.isArray()) {
        for (auto &item : old.aitems()) contents.push_back(item);
    } else if (old.isStream()) {
        contents.push_back(old);
    }
    contents.push_back(pdf.newStream("\nQ\n" + placed));
    page.replaceKey("/Contents", QPDFObjectHandle::newArray(contents));
}

/// Entfernt alles außer Größe, Drehung und Anmerkungen. Die Seite ist eine eigene Kopie; gemeinsam benutzte Objekte
/// werden nur nicht mehr verwiesen und kommen dann nicht in die Datei.
void clearPage(QPDFObjectHandle page) {
    static const std::set<std::string> keep{"/Type", "/Parent", "/MediaBox", "/CropBox", "/Rotate", "/UserUnit", "/Annots"};
    // Sichtbar ist höchstens die MediaBox; ein größerer Ausschnitt würde das neue Bild verschieben.
    QPDFPageObjectHelper helper(page);
    auto media = helper.getMediaBox(false).getArrayAsRectangle(), crop = helper.getCropBox(false).getArrayAsRectangle();
    QPDFObjectHandle::Rectangle box(std::max(media.llx, crop.llx), std::max(media.lly, crop.lly),
                                    std::min(media.urx, crop.urx), std::min(media.ury, crop.ury));
    for (auto &key : page.getKeys()) {
        if (!keep.count(key)) page.removeKey(key);
    }
    if (box.llx < box.urx && box.lly < box.ury) page.replaceKey("/CropBox", QPDFObjectHandle::newFromRectangle(box));
    page.replaceKey("/Resources", QPDFObjectHandle::newDictionary());
}

/// Wie `qpdf --overlay`: in den sichtbaren Ausschnitt eingepasst; die eigene Drehung der Seite wird ausgeglichen
/// (invert_transformations), damit die Überlagerung so steht, wie die Seite angezeigt wird.
void placeOverlay(QPDFObjectHandle page, QPDFObjectHandle form) {
    appendForm(page, form, [&](const std::string &name) {
        QPDFPageObjectHelper helper(page);
        auto box = helper.getCropBox(false).getArrayAsRectangle();
        return helper.placeFormXObject(form, name, box, true, true, true);
    });
}

/// An einer festen Stelle in Seitenkoordinaten.
void placeAt(QPDFObjectHandle page, QPDFObjectHandle form, const std::array<double, 6> &matrix) {
    appendForm(page, form, [&](const std::string &name) {
        std::string placed = "q\n";
        for (double value : matrix) placed += QUtil::double_to_string(value, 6) + " ";
        return placed + "cm\n" + name + " Do\nQ\n";
    });
}

/// Führt Felder wieder zusammen, die auf mehreren Seiten einer Quelle stehen.
///
/// qpdf übernimmt Felder seitenweise und kopiert dabei jedes Mal den ganzen Baum ab dem obersten Feld. Aus einem Feld auf
/// zwei Seiten (oder zwei Feldern unter demselben Elternfeld) würden so getrennte Felder mit umbenanntem Baum
/// („form1+1.name“). Deshalb wandern die Widgets jeder weiteren Seite in den Baum der ersten.
class FieldTrees {
  public:
    /// Nach fixCopiedAnnotations für eine Seite aufrufen; /Annots der Kopie hat noch die Reihenfolge der Quelle.
    /// `dropped`: Positionen in /Annots, die auf keiner Seite der neuen Datei stehen. Ihre Felder entfallen samt Wert.
    void add(QPDFAcroFormDocumentHelper &forms, int source, QPDFObjectHandle page, QPDFObjectHandle original,
             std::set<int> const &dropped) {
        auto copies = page.getKey("/Annots"), originals = original.getKey("/Annots");
        if (!copies.isArray() || !originals.isArray() || copies.getArrayNItems() != originals.getArrayNItems()) return;
        std::map<QPDFObjGen, std::pair<QPDFObjectHandle, QPDFObjectHandle>> tops;   // oberstes Feld → Quelle, Kopie
        std::set<QPDFObjGen> widgets;
        for (int i = 0; i < copies.getArrayNItems(); ++i) {
            auto copy = copies.getArrayItem(i), from = originals.getArrayItem(i);
            if (!copy.isDictionary() || !copy.getKey("/Subtype").isNameAndEquals("/Widget")) continue;
            if (dropped.count(i)) {
                // Ein Feld ohne Baum ist das Widget selbst; aus einem Baum entfernt es `prune`.
                if (copy.isIndirect() && !topOf(copy).hasKey("/Kids")) forms.removeFormFields({topOf(copy).getObjGen()});
            } else if (copy.isIndirect()) {
                widgets.insert(copy.getObjGen());
                placed.insert(copy.getObjGen());
            }
            auto top = topOf(from);
            if (top.isIndirect() && top.hasKey("/Kids")) tops.emplace(top.getObjGen(), std::make_pair(top, topOf(copy)));
        }
        for (auto &[id, trees] : tops) {
            auto known = first.emplace(std::make_pair(source, id), trees.second);
            if (known.second) continue;
            auto target = known.first->second, extra = trees.second;
            if (target.getObjGen() == extra.getObjGen() || !sameShape(target, extra, 0)) continue;
            forms.removeFormFields({extra.getObjGen()});
            graft(target, extra, widgets, 0);
        }
    }

    /// Entfernt aus den übernommenen Bäumen alles, was auf keiner Seite der neuen Datei steht. Sonst enthielte eine
    /// Datei mit einzelnen Seiten auch die Eingaben der weggelassenen.
    void prune(QPDFAcroFormDocumentHelper &forms) {
        std::set<QPDFObjGen> empty;
        for (auto &[id, tree] : first) {
            if (!pruneKids(tree, 0)) empty.insert(tree.getObjGen());
        }
        if (!empty.empty()) forms.removeFormFields(empty);
    }

  private:
    static constexpr int maxDepth = 32;
    std::map<std::pair<int, QPDFObjGen>, QPDFObjectHandle> first;
    std::set<QPDFObjGen> placed;

    static QPDFObjectHandle topOf(QPDFObjectHandle node) {
        for (int depth = 0; depth < maxDepth && node.getKey("/Parent").isDictionary(); ++depth) {
            node = node.getKey("/Parent");
        }
        return node;
    }

    static bool sameShape(QPDFObjectHandle a, QPDFObjectHandle b, int depth) {
        auto left = a.getKey("/Kids"), right = b.getKey("/Kids");
        if (!left.isArray() && !right.isArray()) return true;
        if (depth > maxDepth || !left.isArray() || !right.isArray() ||
            left.getArrayNItems() != right.getArrayNItems()) return false;
        for (int i = 0; i < left.getArrayNItems(); ++i) {
            auto x = left.getArrayItem(i), y = right.getArrayItem(i);
            if (!x.isDictionary() || !y.isDictionary() || !sameShape(x, y, depth + 1)) return false;
        }
        return true;
    }

    static void graft(QPDFObjectHandle target, QPDFObjectHandle extra, std::set<QPDFObjGen> const &widgets, int depth) {
        auto left = target.getKey("/Kids"), right = extra.getKey("/Kids");
        for (int i = 0; i < left.getArrayNItems(); ++i) {
            auto kid = right.getArrayItem(i);
            if (kid.getKey("/Kids").isArray()) {
                graft(left.getArrayItem(i), kid, widgets, depth + 1);
            } else if (widgets.count(kid.getObjGen())) {
                kid.replaceKey("/Parent", target);
                left.setArrayItem(i, kid);
            }
        }
    }

    /// Gibt zurück, ob von dem Teilbaum etwas übrig ist.
    bool pruneKids(QPDFObjectHandle node, int depth) {
        auto kids = node.getKey("/Kids");
        if (!kids.isArray() || depth > maxDepth) return placed.count(node.getObjGen()) != 0;
        std::vector<QPDFObjectHandle> keep;
        for (auto &kid : kids.aitems()) {
            if (kid.isDictionary() && pruneKids(kid, depth + 1)) keep.push_back(kid);
        }
        node.replaceKey("/Kids", QPDFObjectHandle::newArray(keep));
        return !keep.empty();
    }
};

/// Entfernt aus den Ressourcen jeder Seite, was ihr Inhalt nicht benutzt. Seiten, deren Inhalt sich nicht lesen lässt,
/// bleiben unverändert.
void removeUnusedResources(QPDF &pdf) {
    QPDFPageDocumentHelper pages(pdf);
    pages.pushInheritedAttributesToPage();
    for (auto &page : pages.getAllPages()) {
        auto object = page.getObjectHandle();
        auto resources = object.getKey("/Resources");
        if (!resources.isDictionary()) continue;
        // Eigene Kopien von /Resources und seinen Unterverzeichnissen (/Font, /XObject, …), damit gemeinsam benutzte
        // Verzeichnisse nie für alle Seiten gekürzt werden. qpdf 12 trennt sie auch selbst; die Kopie sichert das
        // unabhängig von der qpdf-Version ab (Test: testSharedResourcesStayCompleteForEveryPage).
        resources = resources.shallowCopy();
        for (auto &key : resources.getKeys()) {
            auto category = resources.getKey(key);
            if (category.isDictionary()) resources.replaceKey(key, category.shallowCopy());
        }
        object.replaceKey("/Resources", resources);
        try {
            page.removeUnreferencedResources();
        } catch (std::exception &) {
            // Inhalt nicht lesbar: Ressourcen lieber behalten.
        }
    }
}

/// Komponenten eines Farbraums: 1 (Grau), 3 (RGB) oder 0 (alles andere, wird nicht verkleinert).
int colorComponents(QPDFObjectHandle space) {
    if (space.isName()) {
        auto name = space.getName();
        if (name == "/DeviceGray" || name == "/G") return 1;
        if (name == "/DeviceRGB" || name == "/RGB") return 3;
        return 0;
    }
    if (!space.isArray() || space.getArrayNItems() < 2) return 0;
    auto family = space.getArrayItem(0);
    if (family.isNameAndEquals("/CalGray")) return 1;
    if (family.isNameAndEquals("/CalRGB")) return 3;
    if (family.isNameAndEquals("/ICCBased")) {
        auto profile = space.getArrayItem(1);
        if (!profile.isStream()) return 0;
        auto n = profile.getDict().getKey("/N");
        if (n.isInteger() && (n.getIntValue() == 1 || n.getIntValue() == 3)) return int(n.getIntValue());
    }
    return 0;
}

/// Verkleinert die Bilder aller Seiten über die Rückrufe des Composers. Jedes Bild wird nur einmal bearbeitet,
/// gemessen an der größten Seite, auf der es vorkommt.
void reduceImages(QPDF &pdf, QKComposer &composer) {
    std::map<QPDFObjGen, std::pair<QPDFObjectHandle, double>> images;
    for (auto &page : QPDFPageDocumentHelper(pdf).getAllPages()) {
        auto box = page.getMediaBox(false).getArrayAsRectangle();
        double side = std::max(std::abs(box.urx - box.llx), std::abs(box.ury - box.lly));
        page.forEachImage(true, [&](QPDFObjectHandle &object, QPDFObjectHandle &, std::string const &) {
            auto &entry = images[object.getObjGen()];
            entry.first = object;
            entry.second = std::max(entry.second, side);
        });
    }
    for (auto &[id, entry] : images) {
        auto object = entry.first;
        auto dict = object.getDict();
        auto width = dict.getKey("/Width"), height = dict.getKey("/Height"), bits = dict.getKey("/BitsPerComponent");
        if (!width.isInteger() || !height.isInteger()) continue;
        QKImageInfo info{};
        info.width = int(width.getIntValue());
        info.height = int(height.getIntValue());
        info.components = colorComponents(dict.getKey("/ColorSpace"));
        info.bits_per_component = bits.isInteger() ? int(bits.getIntValue()) : 0;
        info.has_mask = dict.hasKey("/SMask") || dict.hasKey("/Mask") ||
                        (dict.getKey("/ImageMask").isBool() && dict.getKey("/ImageMask").getBoolValue());
        info.has_decode = dict.hasKey("/Decode");
        info.page_long_side = entry.second;
        int targetWidth = 0, targetHeight = 0;
        if (!composer.imageTarget(composer.imageContext, &info, &targetWidth, &targetHeight)) continue;
        if (targetWidth <= 0 || targetHeight <= 0) continue;

        std::shared_ptr<Buffer> pixels;
        size_t rawSize = 0;
        try {
            pixels = object.getStreamData(qpdf_dl_all);
            rawSize = object.getRawStreamData()->getSize();
        } catch (std::exception &) {
            continue;   // z. B. JPEG 2000 oder JBIG2: qpdf dekodiert das nicht, das Bild bleibt.
        }
        if (pixels->getSize() != size_t(info.width) * size_t(info.height) * size_t(info.components)) continue;

        unsigned char *jpeg = nullptr;
        size_t jpegLength = 0;
        int ok = composer.imageEncode(composer.imageContext, &info, pixels->getBuffer(), pixels->getSize(),
                                      targetWidth, targetHeight, &jpeg, &jpegLength);
        std::string data;
        if (ok && jpeg) data.assign(reinterpret_cast<char *>(jpeg), jpegLength);
        std::free(jpeg);
        if (!ok || data.empty() || data.size() >= rawSize) continue;   // nur ersetzen, wenn es kleiner wird

        object.replaceStreamData(data, QPDFObjectHandle::newName("/DCTDecode"), QPDFObjectHandle::newNull());
        dict.replaceKey("/Width", QPDFObjectHandle::newInteger(targetWidth));
        dict.replaceKey("/Height", QPDFObjectHandle::newInteger(targetHeight));
        dict.replaceKey("/BitsPerComponent", QPDFObjectHandle::newInteger(8));
    }
}

/// Das Widget eines Formularfelds an Position `index` in /Annots einer Quellseite. Wirft, wenn dort keines ist.
QPDFObjectHandle widgetAt(QKComposer &composer, int source, int page, int index) {
    if (source < 0 || size_t(source) >= composer.sources.size()) throw std::runtime_error("unknown source");
    auto &pages = composer.sources[size_t(source)]->pages;
    if (page < 0 || size_t(page) >= pages.size()) throw std::runtime_error("unknown page");
    auto annotations = pages[size_t(page)].getObjectHandle().getKey("/Annots");
    if (!annotations.isArray() || index < 0 || index >= annotations.getArrayNItems()) {
        throw std::runtime_error("unknown form field");
    }
    auto widget = annotations.getArrayItem(index);
    if (!widget.isDictionary() || !widget.getKey("/Subtype").isNameAndEquals("/Widget")) {
        throw std::runtime_error("not a form field");
    }
    return widget;
}

/// Das Feld, zu dem ein Widget gehört: das Widget selbst oder der nächste Vorfahr mit einem Namen (/T). Werte in den
/// Wörterbüchern dazwischen würden den des Felds verdecken und werden entfernt.
QPDFObjectHandle fieldOf(QPDFObjectHandle widget) {
    auto node = widget;
    for (int depth = 0; depth < 32 && !node.hasKey("/T"); ++depth) {
        auto parent = node.getKey("/Parent");
        if (!parent.isDictionary()) break;
        node.removeKey("/V");
        node = parent;
    }
    return node;
}

/// Name des Zustands „an“ eines Kästchens oder Optionsfelds: der erste Eintrag in /AP /N außer /Off. Leer, wenn es
/// keinen gibt.
std::string onState(QPDFObjectHandle widget) {
    auto normal = widget.getKey("/AP").getKeyIfDict("/N");
    if (!normal.isDictionary()) return "";
    for (auto &key : normal.getKeys()) {
        if (key != "/Off") return key;
    }
    return "";
}

// MARK: Suche nach geschwärztem Inhalt

using StreamID = std::pair<size_t, unsigned long long>;   // Länge und FNV-1a der dekodierten Daten

/// Ein kurzer Strom ohne Text und Inline-Bild, z. B. „Bild formatfüllend zeichnen“: verrät nichts und kann im neuen Bild
/// der Seite genauso stehen.
bool isTrivial(QPDFObjectHandle stream) {
    if (stream.getDict().getKey("/Subtype").isNameAndEquals("/Image")) return false;
    std::shared_ptr<Buffer> data;
    try {
        data = stream.getStreamData(qpdf_dl_generalized);
    } catch (std::exception &) {
        return false;
    }
    std::string text(reinterpret_cast<char const *>(data->getBuffer()), data->getSize());
    return text.size() < 256 && text.find_first_of("(<") == std::string::npos && text.find("BI") == std::string::npos;
}

StreamID streamID(QPDFObjectHandle stream) {
    std::shared_ptr<Buffer> data;
    try {
        data = stream.getStreamData(qpdf_dl_generalized);
    } catch (std::exception &) {
        data = stream.getRawStreamData();   // z. B. JPEG: qpdf schreibt es unverändert
    }
    unsigned long long hash = 14695981039346656037ULL;
    for (size_t i = 0; i < data->getSize(); ++i) hash = (hash ^ data->getBuffer()[i]) * 1099511628211ULL;
    return {data->getSize(), hash};
}

/// Merkt sich einen Strom und alles, was er zeichnet. Schriften und Farbprofile nicht: Gleiche Schriften und Profile kann
/// auch die neue Textebene enthalten.
void collectContent(QPDFObjectHandle object, std::set<QPDFObjGen> &seen, std::set<StreamID> &result);

void collectResources(QPDFObjectHandle resources, std::set<QPDFObjGen> &seen, std::set<StreamID> &result) {
    if (!resources.isDictionary()) return;
    for (std::string category : {"/XObject", "/Pattern"}) {
        auto entries = resources.getKey(category);
        if (!entries.isDictionary()) continue;
        for (auto &key : entries.getKeys()) collectContent(entries.getKey(key), seen, result);
    }
}

void collectContent(QPDFObjectHandle object, std::set<QPDFObjGen> &seen, std::set<StreamID> &result) {
    if (object.isArray()) {
        for (auto &item : object.aitems()) collectContent(item, seen, result);
        return;
    }
    if (!object.isStream() || !seen.insert(object.getObjGen()).second) return;
    if (!isTrivial(object)) result.insert(streamID(object));
    auto dict = object.getDict();
    collectContent(dict.getKey("/SMask"), seen, result);
    collectContent(dict.getKey("/Mask"), seen, result);
    collectResources(dict.getKey("/Resources"), seen, result);
}

void collectPage(QPDFObjectHandle page, std::set<QPDFObjGen> &seen, std::set<StreamID> &result) {
    collectContent(page.getKey("/Contents"), seen, result);
    collectResources(page.getKey("/Resources"), seen, result);
}

/// Erscheinungsbilder der Anmerkungen einer Seite (/N, /R, /D, auch je Zustand).
void collectAnnotations(QPDFObjectHandle page, std::set<QPDFObjGen> &seen, std::set<StreamID> &result) {
    auto annotations = page.getKey("/Annots");
    if (!annotations.isArray()) return;
    for (auto &annotation : annotations.aitems()) {
        auto appearance = annotation.isDictionary() ? annotation.getKey("/AP") : QPDFObjectHandle::newNull();
        if (!appearance.isDictionary()) continue;
        for (auto &key : appearance.getKeys()) {
            auto state = appearance.getKey(key);
            if (state.isDictionary()) {
                for (auto &name : state.getKeys()) collectContent(state.getKey(name), seen, result);
            } else {
                collectContent(state, seen, result);
            }
        }
    }
}

}  // namespace

const char *qpdfkit_version(void) {
    return QPDF::QPDFVersion().c_str();
}

QKComposer *qk_composer_new(void) { return new QKComposer(); }

void qk_composer_free(QKComposer *composer) { delete composer; }

QKStatus qk_add_source(QKComposer *composer, const void *bytes, size_t length, const char *password,
                       const char *title, int *index, char *error, size_t error_length) {
    try {
        auto source = std::make_unique<Source>();
        source->bytes.assign(static_cast<const char *>(bytes), length);
        source->pdf = std::make_shared<QPDF>();
        // Keine Warnungen auf die Konsole; Fehler kommen als Ausnahme.
        source->pdf->setSuppressWarnings(true);
        // Beschreibung ohne Dateinamen, damit Fehlermeldungen keine persönlichen Angaben enthalten.
        std::string description = "source " + std::to_string(composer->sources.size() + 1);
        source->pdf->processMemoryFile(description.c_str(), source->bytes.data(), source->bytes.size(), password);
        // Vom Seitenbaum geerbte Eigenschaften (/Resources, /MediaBox, /CropBox, /Rotate) auf jede Seite schieben.
        // Beim Kopieren wird nur die Seite selbst übernommen; ohne diesen Schritt fehlen sonst Schriften, Seitengröße
        // und Drehung. Betrifft nur diese Kopie im Speicher, nie die Datei.
        source->pdf->pushInheritedAttributesToPage();
        source->pages = QPDFPageDocumentHelper(*source->pdf).getAllPages();
        source->forms = std::make_unique<QPDFAcroFormDocumentHelper>(*source->pdf);
        source->outlines = std::make_unique<QPDFOutlineDocumentHelper>(*source->pdf);
        source->title = title ? title : "";
        composer->sources.push_back(std::move(source));
        *index = int(composer->sources.size()) - 1;
        return QK_OK;
    } catch (std::exception &exception) {
        return fail(exception, error, error_length);
    }
}

int qk_source_page_count(QKComposer *composer, int source) {
    if (source < 0 || size_t(source) >= composer->sources.size()) return 0;
    return int(composer->sources[size_t(source)]->pages.size());
}

void qk_add_page(QKComposer *composer, int source, int page_index, int rotation) {
    composer->pages.push_back({source, page_index, rotation});
}

QKStatus qk_add_overlay(QKComposer *composer, const void *bytes, size_t length, int *index, char *error,
                        size_t error_length) {
    try {
        auto overlay = std::make_unique<Overlay>();
        overlay->bytes.assign(static_cast<const char *>(bytes), length);
        overlay->pdf = std::make_shared<QPDF>();
        overlay->pdf->setSuppressWarnings(true);
        std::string description = "overlay " + std::to_string(composer->overlays.size() + 1);
        overlay->pdf->processMemoryFile(description.c_str(), overlay->bytes.data(), overlay->bytes.size());
        if (QPDFPageDocumentHelper(*overlay->pdf).getAllPages().empty()) {
            copyMessage("overlay has no page", error, error_length);
            return QK_FAILED;
        }
        composer->overlays.push_back(std::move(overlay));
        *index = int(composer->overlays.size()) - 1;
        return QK_OK;
    } catch (std::exception &exception) {
        return fail(exception, error, error_length);
    }
}

QKStatus qk_add_annotation(QKComposer *composer, const char *dictionary, const void *appearance, size_t length,
                           int *index, char *error, size_t error_length) {
    try {
        auto annotation = std::make_unique<Annotation>();
        annotation->dictionary = QPDFObjectHandle::parse(dictionary, "annotation");
        if (!annotation->dictionary.isDictionary() ||
            !annotation->dictionary.getKey("/Subtype").isName() ||
            !annotation->dictionary.getKey("/Rect").isRectangle()) {
            copyMessage("annotation dictionary needs /Subtype and /Rect", error, error_length);
            return QK_FAILED;
        }
        auto &ap = annotation->appearance;
        ap.bytes.assign(static_cast<const char *>(appearance), length);
        ap.pdf = std::make_shared<QPDF>();
        ap.pdf->setSuppressWarnings(true);
        std::string description = "annotation " + std::to_string(composer->annotations.size() + 1);
        ap.pdf->processMemoryFile(description.c_str(), ap.bytes.data(), ap.bytes.size());
        if (QPDFPageDocumentHelper(*ap.pdf).getAllPages().empty()) {
            copyMessage("annotation appearance has no page", error, error_length);
            return QK_FAILED;
        }
        composer->annotations.push_back(std::move(annotation));
        *index = int(composer->annotations.size()) - 1;
        return QK_OK;
    } catch (std::exception &exception) {
        return fail(exception, error, error_length);
    }
}

void qk_annotate_last_page(QKComposer *composer, int annotation, int replaces) {
    if (!composer->pages.empty()) composer->pages.back().annotations.emplace_back(annotation, replaces);
}

void qk_drop_annotation_of_last_page(QKComposer *composer, int index) {
    if (!composer->pages.empty()) composer->pages.back().drop.push_back(index);
}

QKStatus qk_set_field_text(QKComposer *composer, int source, int page, int index, const char *const *values,
                           int count, int as_array, char *error, size_t error_length) {
    try {
        auto field = fieldOf(widgetAt(*composer, source, page, index));
        std::vector<QPDFObjectHandle> items;
        for (int i = 0; i < count; ++i) items.push_back(QPDFObjectHandle::newUnicodeString(values[i]));
        if (as_array) {
            field.replaceKey("/V", QPDFObjectHandle::newArray(items));
        } else {
            field.replaceKey("/V", items.empty() ? QPDFObjectHandle::newUnicodeString("") : items.front());
        }
        // Beide beschreiben den alten Wert: formatierter Text (/RV) und Stellen der gewählten Einträge (/I).
        field.removeKey("/RV");
        field.removeKey("/I");
        return QK_OK;
    } catch (std::exception &exception) {
        return fail(exception, error, error_length);
    }
}

QKStatus qk_set_button(QKComposer *composer, int source, int page, int index, int on, char *error,
                       size_t error_length) {
    try {
        auto widget = widgetAt(*composer, source, page, index);
        auto field = fieldOf(widget);
        auto off = QPDFObjectHandle::newName("/Off");
        auto state = onState(widget);
        if (on && state.empty()) throw std::runtime_error("form field has no appearance for its state");
        auto value = on ? QPDFObjectHandle::newName(state) : off;
        field.replaceKey("/V", value);
        widget.replaceKey("/AS", value);
        return QK_OK;
    } catch (std::exception &exception) {
        return fail(exception, error, error_length);
    }
}

QKStatus qk_set_widget_appearance(QKComposer *composer, int source, int page, int index, const void *appearance,
                                  size_t length, int button, char *error, size_t error_length) {
    try {
        auto widget = widgetAt(*composer, source, page, index);
        auto &owner = *composer->sources[size_t(source)];
        auto bytes = std::make_unique<std::string>(static_cast<const char *>(appearance), length);
        auto pdf = std::make_shared<QPDF>();
        pdf->setSuppressWarnings(true);
        pdf->processMemoryFile("form field appearance", bytes->data(), bytes->size());
        auto pages = QPDFPageDocumentHelper(*pdf).getAllPages();
        if (pages.empty()) throw std::runtime_error("form field appearance has no page");
        auto form = owner.pdf->copyForeignObject(pages.front().getFormXObjectForPage(true));
        owner.appearanceBytes.push_back(std::move(bytes));   // müssen leben, bis geschrieben ist
        owner.appearances.push_back(pdf);
        auto normal = form;
        if (button) normal = QPDFObjectHandle::newDictionary({{"/Yes", form}});
        // Neu statt verändert: /AP könnte mit anderen Widgets geteilt sein. /R und /D zeigten noch den alten Wert.
        widget.replaceKey("/AP", QPDFObjectHandle::newDictionary({{"/N", normal}}));
        return QK_OK;
    } catch (std::exception &exception) {
        return fail(exception, error, error_length);
    }
}

QKStatus qk_copy_source(QKComposer *composer, int source, void **bytes, size_t *length, char *error,
                        size_t error_length) {
    try {
        if (source < 0 || size_t(source) >= composer->sources.size()) throw std::runtime_error("unknown source");
        QPDFWriter writer(*composer->sources[size_t(source)]->pdf);
        writer.setOutputMemory();
        writer.setPreserveEncryption(false);
        writer.setStreamDataMode(qpdf_s_preserve);
        writer.write();
        auto buffer = writer.getBufferSharedPointer();
        *bytes = std::malloc(buffer->getSize());
        if (!*bytes) throw std::bad_alloc();
        std::memcpy(*bytes, buffer->getBuffer(), buffer->getSize());
        *length = buffer->getSize();
        return QK_OK;
    } catch (std::exception &exception) {
        return fail(exception, error, error_length);
    }
}

void qk_set_image_reducer(QKComposer *composer, QKImageTarget target, QKImageEncode encode, void *context) {
    composer->imageTarget = target;
    composer->imageEncode = encode;
    composer->imageContext = context;
}

void qk_add_page_with_overlay(QKComposer *composer, int source, int page_index, int rotation, int overlay) {
    composer->pages.push_back({source, page_index, rotation, overlay});
}

void qk_clear_last_page(QKComposer *composer) {
    if (!composer->pages.empty()) composer->pages.back().clear = true;
}

void qk_omit_metadata(QKComposer *composer) { composer->omitMetadata = true; }

QKStatus qk_find_cleared_content(QKComposer *composer, const char *path, const char *password, int *found, char *error,
                                 size_t error_length) {
    try {
        *found = 0;
        std::map<int, std::set<QPDFObjGen>> seen, seenAllowed;   // je Quelle
        std::set<StreamID> cleared, present, allowed;
        auto page = [&](PageSpec const &spec) {
            if (spec.source < 0 || size_t(spec.source) >= composer->sources.size()) throw std::runtime_error("unknown source");
            auto &pages = composer->sources[size_t(spec.source)]->pages;
            if (spec.index < 0 || size_t(spec.index) >= pages.size()) throw std::runtime_error("unknown page");
            return pages[size_t(spec.index)].getObjectHandle();
        };
        for (auto &spec : composer->pages) {
            if (spec.clear) collectPage(page(spec), seen[spec.source], cleared);
        }
        QPDF pdf;
        pdf.setSuppressWarnings(true);
        pdf.processFile(path, password);
        for (auto &object : pdf.getAllObjects()) {
            if (!object.isStream()) continue;
            auto id = streamID(object);
            if (cleared.count(id)) present.insert(id);
        }
        if (present.empty()) return QK_OK;
        for (auto &spec : composer->pages) {
            if (!spec.clear) collectPage(page(spec), seenAllowed[spec.source], allowed);
            collectAnnotations(page(spec), seenAllowed[spec.source], allowed);
        }
        *found = int(std::count_if(present.begin(), present.end(), [&](auto &id) { return !allowed.count(id); }));
        return QK_OK;
    } catch (std::exception &exception) {
        return fail(exception, error, error_length);
    }
}

void qk_place_overlay_on_last_page(QKComposer *composer, int overlay, const double *matrix) {
    if (composer->pages.empty()) return;
    std::array<double, 6> values;
    std::copy(matrix, matrix + 6, values.begin());
    composer->pages.back().placements.emplace_back(overlay, values);
}

QKStatus qk_write(QKComposer *composer, const char *path, const char *password, const char *creator, int compact,
                  char *error, size_t error_length) {
    try {
        auto &sources = composer->sources;
        for (auto &spec : composer->pages) {
            if (spec.source < 0 || size_t(spec.source) >= sources.size() || spec.index < 0 ||
                size_t(spec.index) >= sources[size_t(spec.source)]->pages.size()) {
                copyMessage("page reference out of range", error, error_length);
                return QK_FAILED;
            }
            if (spec.overlay < -1 || spec.overlay >= int(composer->overlays.size())) {
                copyMessage("overlay reference out of range", error, error_length);
                return QK_FAILED;
            }
            for (auto &placement : spec.placements) {
                if (placement.first < 0 || placement.first >= int(composer->overlays.size())) {
                    copyMessage("overlay reference out of range", error, error_length);
                    return QK_FAILED;
                }
            }
            for (auto &[annotation, replaces] : spec.annotations) {
                if (annotation < 0 || annotation >= int(composer->annotations.size())) {
                    copyMessage("annotation reference out of range", error, error_length);
                    return QK_FAILED;
                }
            }
        }

        QPDF out;
        out.emptyPDF();
        out.setSuppressWarnings(true);
        QPDFPageDocumentHelper outPages(out);
        QPDFAcroFormDocumentHelper outForms(out);

        // 1. Seiten kopieren. (Quelle, Seitenobjekt) → erste Kopie; dorthin zeigen Links und Inhaltsverzeichnis.
        std::map<std::pair<int, QPDFObjGen>, QPDFObjectHandle> firstCopy;
        std::vector<std::pair<QPDFObjectHandle, int>> copied;   // Kopie und ihre Quelle, in Planreihenfolge
        std::set<QPDFObjGen> used;
        // Unveränderte Vorlage jeder kopierten Seite. Weitere Vorkommen derselben Seite entstehen aus ihr, nicht aus
        // der schon gedrehten oder überlagerten ersten Kopie. Die Vorlage selbst gelangt nicht in die Datei.
        std::map<QPDFObjGen, QPDFObjectHandle> pristine;
        std::map<int, QPDFObjectHandle> overlayForms;   // je Überlagerung ein Formular-XObject in der neuen Datei
        bool needAppearances = false;
        FieldTrees fieldTrees;
        for (auto &spec : composer->pages) {
            auto &source = *sources[size_t(spec.source)];
            auto original = source.pages[size_t(spec.index)].getObjectHandle();
            auto copy = out.copyForeignObject(original);
            bool duplicate = !used.insert(copy.getObjGen()).second;
            if (!duplicate) {
                pristine.emplace(copy.getObjGen(), QPDFPageObjectHelper(copy).shallowCopyPage().getObjectHandle());
            } else {
                // Eine Seite zum zweiten Mal: eigene Seite mit eigenen Anmerkungen (eine Anmerkung gehört zu genau
                // einer Seite).
                copy = QPDFPageObjectHelper(pristine.at(copy.getObjGen())).shallowCopyPage().getObjectHandle();
                used.insert(copy.getObjGen());
                auto annotations = copy.getKey("/Annots");
                if (annotations.isArray()) {
                    std::vector<QPDFObjectHandle> own;
                    for (auto &annotation : annotations.aitems()) {
                        auto clone = out.makeIndirectObject(annotation.shallowCopy());
                        clone.replaceKey("/P", copy);
                        own.push_back(clone);
                    }
                    copy.replaceKey("/Annots", QPDFObjectHandle::newArray(own));
                }
            }
            QPDFPageObjectHelper page(copy);
            outPages.addPage(page, false);
            if (!duplicate) {
                // Formularfelder ins Formularverzeichnis der neuen Datei übernehmen (bei Namensgleichheit benennt
                // qpdf um).
                outForms.fixCopiedAnnotations(copy, original, *source.forms);
                // Steht dieselbe Seite noch einmal ohne die Schwärzung im Ergebnis, bleibt das Feld dort ausfüllbar.
                std::set<int> dropped;
                for (int index : spec.drop) {
                    bool elsewhere = std::any_of(composer->pages.begin(), composer->pages.end(), [&](auto &other) {
                        return other.source == spec.source && other.index == spec.index &&
                               std::find(other.drop.begin(), other.drop.end(), index) == other.drop.end();
                    });
                    if (!elsewhere) dropped.insert(index);
                }
                fieldTrees.add(outForms, spec.source, copy, original, dropped);
                if (source.forms->getNeedAppearances()) needAppearances = true;
            }
            // Erst überlagern, dann drehen: Die Überlagerung passt zur Seite, wie die Quelle sie anzeigt, und dreht
            // sich danach mit ihr.
            auto overlayForm = [&](int index) {
                auto form = overlayForms.find(index);
                if (form == overlayForms.end()) {
                    auto overlayPage =
                        QPDFPageDocumentHelper(*composer->overlays[size_t(index)]->pdf).getAllPages().front();
                    auto foreign = overlayPage.getFormXObjectForPage(true);
                    form = overlayForms.emplace(index, out.copyForeignObject(foreign)).first;
                }
                return form->second;
            };
            if (spec.clear) clearPage(copy);
            if (spec.overlay >= 0) placeOverlay(copy, overlayForm(spec.overlay));
            for (auto &placement : spec.placements) placeAt(copy, overlayForm(placement.first), placement.second);
            if (spec.rotation % 360 != 0) page.rotatePage(spec.rotation, true);
            composeAnnotations(out, copy, original, spec, composer->annotations);
            firstCopy.emplace(std::make_pair(spec.source, original.getObjGen()), copy);
            copied.emplace_back(copy, spec.source);
        }
        fieldTrees.prune(outForms);
        outForms.invalidateCache();
        if (needAppearances) outForms.setNeedAppearances(true);

        // 2. Interne Links: benannte Ziele über die Quelle auflösen; Links auf Seiten außerhalb des Ergebnisses
        //    entfernen (der Text bleibt).
        std::set<QPDFObjGen> inResult;
        for (auto &entry : copied) inResult.insert(entry.first.getObjGen());
        for (auto &entry : copied) {
            auto page = entry.first;
            auto &source = *sources[size_t(entry.second)];
            auto annotations = page.getKey("/Annots");
            if (!annotations.isArray()) continue;
            std::vector<QPDFObjectHandle> keep;
            for (auto &annotation : annotations.aitems()) {
                if (!annotation.getKey("/Subtype").isNameAndEquals("/Link")) {
                    keep.push_back(annotation);
                    continue;
                }
                auto destination = linkDestination(annotation);
                if (!destination) {
                    keep.push_back(annotation);   // externer Link oder andere Aktion
                    continue;
                }
                if (destination.isName() || destination.isString()) {
                    auto resolved = source.outlines->resolveNamedDest(destination);
                    auto target = resolved.isArray() && resolved.getArrayNItems() > 0
                                      ? firstCopy.find({entry.second, resolved.getArrayItem(0).getObjGen()})
                                      : firstCopy.end();
                    if (target == firstCopy.end()) continue;   // Ziel nicht im Ergebnis
                    auto items = resolved.getArrayAsVector();
                    items[0] = target->second;
                    setLinkDestination(annotation, QPDFObjectHandle::newArray(items));
                    keep.push_back(annotation);
                    continue;
                }
                if (destination.isArray() && destination.getArrayNItems() > 0 &&
                    destination.getArrayItem(0).isIndirect() &&
                    !inResult.count(destination.getArrayItem(0).getObjGen())) {
                    continue;   // Zielseite nicht im Ergebnis
                }
                keep.push_back(annotation);
            }
            page.replaceKey("/Annots", QPDFObjectHandle::newArray(keep));
        }

        // 3. Inhaltsverzeichnis aus den Quellen neu aufbauen, nur mit Zielen im Ergebnis.
        std::function<bool(QPDFOutlineObjectHelper &, int, OutlineItem &)> collect =
            [&](QPDFOutlineObjectHelper &outline, int source, OutlineItem &item) {
                item.title = outline.getTitle();
                item.count = outline.getCount();
                auto destination = outline.getDest();   // löst benannte Ziele auf
                if (destination.isArray() && destination.getArrayNItems() > 0) {
                    auto target = firstCopy.find({source, destination.getArrayItem(0).getObjGen()});
                    if (target != firstCopy.end()) {
                        auto items = destination.getArrayAsVector();
                        items[0] = target->second;
                        item.destination = QPDFObjectHandle::newArray(items);
                    }
                }
                for (auto &kid : outline.getKids()) {
                    OutlineItem child;
                    if (collect(kid, source, child)) item.kids.push_back(child);
                }
                return item.destination.isInitialized() || !item.kids.empty();
            };
        std::vector<OutlineItem> groups;
        std::set<int> seen;
        for (auto &spec : composer->pages) {
            if (!seen.insert(spec.source).second) continue;
            auto &source = *sources[size_t(spec.source)];
            OutlineItem group;
            group.title = source.title;
            for (auto &top : source.outlines->getTopLevelOutlines()) {
                OutlineItem item;
                if (collect(top, spec.source, item)) group.kids.push_back(item);
            }
            if (group.kids.empty()) continue;
            // Die Gruppe zeigt auf die erste Seite dieser Quelle im Ergebnis, oben links.
            for (auto &entry : copied) {
                if (entry.second == spec.source) {
                    group.destination = QPDFObjectHandle::newArray(
                        {entry.first, QPDFObjectHandle::newName("/Fit")});
                    break;
                }
            }
            group.count = int(group.kids.size());
            groups.push_back(group);
        }
        std::function<QPDFObjectHandle(const OutlineItem &, QPDFObjectHandle)> make =
            [&](const OutlineItem &item, QPDFObjectHandle parent) {
                auto dictionary = out.makeIndirectObject(QPDFObjectHandle::newDictionary());
                dictionary.replaceKey("/Title", QPDFObjectHandle::newUnicodeString(item.title));
                dictionary.replaceKey("/Parent", parent);
                if (item.destination.isInitialized()) dictionary.replaceKey("/Dest", item.destination);
                QPDFObjectHandle previous;
                for (size_t index = 0; index < item.kids.size(); ++index) {
                    auto kid = make(item.kids[index], dictionary);
                    if (index == 0) dictionary.replaceKey("/First", kid);
                    if (previous.isInitialized()) {
                        previous.replaceKey("/Next", kid);
                        kid.replaceKey("/Prev", previous);
                    }
                    previous = kid;
                }
                if (previous.isInitialized()) {
                    dictionary.replaceKey("/Last", previous);
                    int visible = int(item.kids.size());
                    dictionary.replaceKey("/Count", QPDFObjectHandle::newInteger(item.count > 0 ? visible : -visible));
                }
                return dictionary;
            };
        if (!groups.empty()) {
            OutlineItem root;
            root.count = 1;
            // Eine Quelle: ihre Einträge direkt; mehrere: je ein Eintrag mit dem Dateinamen.
            root.kids = groups.size() == 1 ? groups[0].kids : groups;
            auto outlines = make(root, QPDFObjectHandle::newNull());
            outlines.removeKey("/Parent");
            outlines.removeKey("/Title");
            outlines.replaceKey("/Type", QPDFObjectHandle::newName("/Outlines"));
            out.getRoot().replaceKey("/Outlines", outlines);
        }

        // 4. Metadaten der ersten Quelle, Ersteller „PDF to me“.
        auto info = out.makeIndirectObject(QPDFObjectHandle::newDictionary());
        if (!composer->pages.empty() && !composer->omitMetadata) {
            auto sourceInfo = sources[size_t(composer->pages.front().source)]->pdf->getTrailer().getKey("/Info");
            if (sourceInfo.isDictionary()) {
                for (auto key : {"/Title", "/Author", "/Subject", "/Keywords"}) {
                    auto value = sourceInfo.getKey(key);
                    if (value.isString()) info.replaceKey(key, QPDFObjectHandle::newString(value.getStringValue()));
                }
            }
        }
        if (creator) info.replaceKey("/Creator", QPDFObjectHandle::newUnicodeString(creator));
        out.getTrailer().replaceKey("/Info", info);

        // 5. Verlustfrei verkleinern: Ressourcen, die der Inhalt einer Seite nicht benutzt, fallen weg (etwa Schriften
        //    und Bilder anderer Seiten, mit denen eine Quellseite ihre Ressourcen teilte).
        if (compact) removeUnusedResources(out);

        // 6. Auf Wunsch Bilder verkleinern (verlustbehaftet; Entscheidung und JPEG kommen aus Swift).
        if (composer->imageTarget && composer->imageEncode) reduceImages(out, *composer);

        // 7. Schreiben, auf Wunsch mit Passwort (AES-256, alle Rechte für den Besitzer des Passworts).
        QPDFWriter writer(out, path);
        if (compact) {
            // Objekt-Streams, Flate auf höchster Stufe auch für schon komprimierte Streams. Bilder in JPEG (DCT)
            // bleiben unberührt.
            Pl_Flate::setCompressionLevel(9);
            writer.setObjectStreamMode(qpdf_o_generate);
            writer.setCompressStreams(true);
            writer.setDecodeLevel(qpdf_dl_generalized);
            writer.setRecompressFlate(true);
        }
        if (password && *password) {
            writer.setR6EncryptionParameters(password, password, true, true, true, true, true, true, qpdf_r3p_full,
                                             true);
        }
        writer.write();
        return QK_OK;
    } catch (std::exception &exception) {
        return fail(exception, error, error_length);
    }
}

QKStatus qk_check(const char *path, const char *password, int *page_count, int *warnings, char *error,
                  size_t error_length) {
    try {
        QPDF pdf;
        pdf.setSuppressWarnings(true);
        pdf.processFile(path, password);
        *page_count = int(QPDFPageDocumentHelper(pdf).getAllPages().size());
        // Alles einmal ins Leere schreiben: liest jedes Objekt und dekodiert die Datenströme (wie qpdf --check).
        Pl_Discard discard;
        QPDFWriter writer(pdf);
        writer.setOutputPipeline(&discard);
        writer.setDecodeLevel(qpdf_dl_generalized);
        writer.write();
        *warnings = int(pdf.getWarnings().size());
        return QK_OK;
    } catch (std::exception &exception) {
        return fail(exception, error, error_length);
    }
}
