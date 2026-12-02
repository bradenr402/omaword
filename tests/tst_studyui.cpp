#include "testenvironment.h"
#include <QtTest/QTest>
#include <QApplication>
#include <QClipboard>
#include <functional>
#include <QCryptographicHash>
#include <QSqlRecord>
#include <QFile>
#include <QJSValue>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQuickItem>
#include <QQuickStyle>
#include <QQuickTextDocument>
#include <QQuickWindow>
#include <QRegularExpression>
#include <QSignalSpy>
#include <QSqlDatabase>
#include <QSqlQuery>
#include <QTemporaryDir>
#include <QTextBlock>
#include <QTextCursor>
#include <QTextDocument>
#include <QUuid>
#include "aofixture.h"
#include "studyfixture.h"
#include "biblebackend.h"
#include "blockdocument.h"
#include "desktop.h"
#include "soundeffects.h"
#include "versioncatalog.h"

class MockCatalog : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QVariantList entries MEMBER entries NOTIFY changed)
    Q_PROPERTY(bool busy MEMBER busy NOTIFY changed)
    Q_PROPERTY(double progress MEMBER progress NOTIFY changed)
    Q_PROPERTY(QString error MEMBER error NOTIFY changed)
public:
    QVariantList entries;
    bool busy = false;
    double progress = 0;
    QString error;
    Q_INVOKABLE void download(const QString &id) { busy = true; emit changed(); emit requested(id); }
    Q_INVOKABLE void cancel() { busy = false; emit changed(); }
    Q_INVOKABLE void clearError() { error.clear(); emit changed(); }
    void finish(const QUrl &url) { busy = false; progress = 1; emit changed(); emit downloadFinished(url); }
signals:
    void changed();
    void requested(const QString &id);
    void downloadFinished(const QUrl &url);
};

// Study features: words of Jesus, Re-import offers, the See also panel, and
// reader footnote markers, against a small original fixture with \wj, \f,
// \x, and \r markup.
class StudyUiTest : public QObject
{
    Q_OBJECT
    QTemporaryDir fixtures;
    std::unique_ptr<QTemporaryDir> session;
    std::unique_ptr<BibleBackend> bible;
    std::unique_ptr<Desktop> desktop;
    std::unique_ptr<SoundEffects> sounds;
    std::unique_ptr<MockCatalog> catalog;
    std::unique_ptr<QQmlApplicationEngine> engine;
    QQuickWindow *window = nullptr;
    QStringList warnings;
    QString source, revised, other, third;
    // AO Lab's commentaries and words, for the study library to download.
    StudyFixture::Network ao;
    StudyLibrary *study() const { return qobject_cast<StudyLibrary *>(bible->study()); }
    QString installedFile() const {
        QString path;
        {
            auto db = QSqlDatabase::addDatabase("QSQLITE", "study-installed");
            db.setDatabaseName(bible->dataDirectory() + "/personal.sqlite");
            if (db.open()) {
                QSqlQuery q(db); q.prepare("SELECT path FROM installed WHERE version_id=?"); q.addBindValue(bible->versionId());
                if (q.exec() && q.next()) path = bible->dataDirectory() + '/' + q.value(0).toString();
            }
        }
        QSqlDatabase::removeDatabase("study-installed");
        return path;
    }
    static bool edition(const QString &path, const QString &revision = {}) {
        return AoFixture::studyEdition(path, revision);
    }
    static QVariant value(QVariant v) { return v.metaType() == QMetaType::fromType<QJSValue>() ? v.value<QJSValue>().toVariant() : v; }
    static QQuickItem *visual(QQuickItem *root, const QString &name) {
        if (root->objectName() == name) return root;
        for (auto child : root->childItems()) if (auto found = visual(child, name)) return found;
        return nullptr;
    }
    QObject *object(const QString &name) const {
        if (auto found = window->findChild<QObject *>(name)) return found;
        return visual(window->contentItem(), name);
    }
    QQuickItem *item(const QString &name) const { return qobject_cast<QQuickItem *>(object(name)); }
    QVariant prop(const char *name) const { return value(window->property(name)); }
    static QTextDocument *document(QObject *body) {
        const auto quick = body ? body->property("textDocument").value<QQuickTextDocument *>() : nullptr;
        return quick ? quick->textDocument() : nullptr;
    }
    static QRectF caret(QObject *body, int position) {
        QRectF rect;
        QMetaObject::invokeMethod(body, "positionToRectangle", Q_RETURN_ARG(QRectF, rect), Q_ARG(int, position));
        return rect;
    }
    // The chapter read's (views beside, or made ahead, have their own).
    BlockDocument *blockMapping() const { auto reader = window->findChild<QObject *>("blockReader"); return reader ? reader->findChild<BlockDocument *>() : nullptr; }
    void call(const char *method) { QVERIFY(QMetaObject::invokeMethod(window, method)); QCoreApplication::processEvents(); }
    void key(Qt::Key key, Qt::KeyboardModifiers mods = Qt::NoModifier) { QTest::keyClick(window, key, mods); QCoreApplication::processEvents(); }
    void type(const QString &text) { for (const auto c : text) QTest::keyClick(window, c.toLatin1()); QCoreApplication::processEvents(); }
    void install(const QString &file) {
        bible->importAo(QUrl::fromLocalFile(file)); QTRY_VERIFY_WITH_TIMEOUT(!bible->busy(), 30000);
        QVERIFY2(bible->ready() && bible->error().isEmpty(), qPrintable(bible->error()));
    }
    void navigate(const QString &reference) {
        QVERIFY(bible->navigate(reference)); call("readerFocus"); QTRY_VERIFY(!prop("restoringPosition").toBool());
        // Within the chapter shown the reader then slides there: let it land
        // before anything on screen is measured or clicked.
        QTRY_VERIFY(!object("readerSlide")->property("running").toBool());
    }
    void setMode(const QString &mode) {
        bible->setReadingMode(mode); QTRY_COMPARE(prop("continuousReader").toBool(), mode != "verse");
        QTest::qWait(50); QCoreApplication::processEvents();
    }
    // Foreground of the first character of `needle` in a rendered document.
    static QColor colorAt(QTextDocument *doc, const QString &needle) {
        if (!doc) return {};
        const int at = doc->toPlainText().indexOf(needle);
        if (at < 0) return {};
        QTextCursor cursor(doc); cursor.setPosition(at + 1);
        const auto format = cursor.charFormat();
        return format.hasProperty(QTextFormat::ForegroundBrush) ? format.foreground().color() : QColor();
    }
    QObject *renderedBody(int verse) const {
        return prop("continuousReader").toBool() ? object("blockBody") : object("verseBody" + QString::number(verse));
    }
    // The top left of a verse's text in the Verse layout, in the window.
    QPointF verseScenePoint(int verse) const {
        auto body = qobject_cast<QQuickItem *>(object("verseBody" + QString::number(verse)));
        return body ? body->mapToScene(QPointF(0, 0)) : QPointF();
    }

private slots:
    void initTestCase() {
        source = fixtures.filePath("study_usfm.zip"); QVERIFY(edition(source));
        revised = fixtures.filePath("study_revised.json"); QVERIFY(edition(revised, "revision-2"));
        // Other editions of John 1:1 (different internal IDs): one for the
        // wrong-file check, and a third version for Open beside's choice.
        const auto oneVerse = [](const QString &path, const QString &id, const QString &text) {
            QVERIFY(AoFixture::write(path, AoFixture::complete(id, {AoFixture::book("JHN", 1, {AoFixture::chapter(1, {AoFixture::verse(1, {text})})})}, id == "other" ? "Another fixture" : "Third fixture")));
        };
        other = fixtures.filePath("other_usfm.zip");
        oneVerse(other, "other", "Another edition.");
        third = fixtures.filePath("third_usfm.zip");
        oneVerse(third, "third", "A third edition.");
    }
    void init() {
        // A position past a verse's text (a stale footnote marker) is a bug, not noise.
        QTest::failOnWarning(QRegularExpression("QTextCursor::setPosition"));
        session = std::make_unique<QTemporaryDir>(); qputenv("XDG_DATA_HOME", session->path().toUtf8());
        bible = std::make_unique<BibleBackend>(); install(source); bible->setReadingMode("verse");
        ao.bodies.clear(); ao.paths.clear(); ao.hold = false;
        bible->setStudyDependencies(StudyFixture::dependencies(ao, {}));
        if (QByteArray(QTest::currentTestFunction()).startsWith("reimport") || QByteArray(QTest::currentTestFunction()) == "wordsOfJesusUnsupported") {
            // An installed generation from before schema 4, with a note to keep.
            QVERIFY(bible->navigate("John 3:16")); bible->selectVerses(16, 16); bible->setNoteText("Kept note");
            if (QByteArray(QTest::currentTestFunction()) == "wordsOfJesusUnsupported") install(other);
        }
        desktop = std::make_unique<Desktop>(); sounds = std::make_unique<SoundEffects>(nullptr, session->filePath("sound.ini"), false); catalog = std::make_unique<MockCatalog>();
        engine = std::make_unique<QQmlApplicationEngine>(); warnings.clear();
        connect(engine.get(), &QQmlEngine::warnings, this, [this](const QList<QQmlError> &errors) { for (const auto &error : errors) warnings << error.toString(); });
        engine->rootContext()->setContextProperty("bible", bible.get());
        engine->rootContext()->setContextProperty("desktop", desktop.get());
        engine->rootContext()->setContextProperty("sounds", sounds.get());
        engine->rootContext()->setContextProperty("catalog", catalog.get());
        engine->load(QUrl::fromLocalFile(QFINDTESTDATA("../qml/Main.qml")));
        QVERIFY2(!engine->rootObjects().isEmpty(), qPrintable(warnings.join('\n')));
        window = qobject_cast<QQuickWindow *>(engine->rootObjects().first()); QVERIFY(window);
        window->resize(1100, 800);
        window->requestActivate(); QVERIFY(QTest::qWaitForWindowExposed(window)); QTRY_VERIFY(window->isActive());
        window->setProperty("historyDwellMs", 3600000);
        navigate(QByteArray(QTest::currentTestFunction()) == "wordsOfJesusUnsupported" ? "John 1:1" : "John 3:3");
    }
    void cleanup() {
        engine.reset(); window = nullptr; catalog.reset(); sounds.reset(); desktop.reset(); bible.reset(); session.reset();
        QVERIFY2(warnings.isEmpty(), qPrintable(warnings.join('\n')));
    }

    void wordsOfJesusColorWithoutLayoutChange() {
        QVERIFY(bible->hasWordsOfJesus()); QVERIFY(!bible->wordsOfJesus());
        const QColor red = desktop->property("color1").value<QColor>(); QVERIFY(red.isValid());
        for (const QString mode : {"verse", "paragraph", "block"}) {
            setMode(mode); navigate("John 3:3");
            auto body = renderedBody(3); QVERIFY(body);
            QTRY_VERIFY(document(body) && document(body)->toPlainText().contains("Truly I tell you"));
            QVERIFY2(!colorAt(document(body), "Truly").isValid() || colorAt(document(body), "Truly") != red, qPrintable(mode));
            const QString text = document(body)->toPlainText();
            const int after = text.indexOf("he cannot see");
            const QRectF before = caret(body, after);
            const double height = body->property("contentHeight").toDouble();
            key(Qt::Key_J, Qt::AltModifier);
            QTRY_VERIFY(bible->wordsOfJesus());
            body = renderedBody(3);
            QTRY_COMPARE(colorAt(document(body), "Truly"), red);
            // Text outside the span keeps the theme color.
            QVERIFY(colorAt(document(body), "Jesus answered") != red);
            QCOMPARE(document(body)->toPlainText(), text);
            QCOMPARE(body->property("contentHeight").toDouble(), height);
            QCOMPARE(caret(body, after), before);
            key(Qt::Key_J, Qt::AltModifier);
            QTRY_VERIFY(!bible->wordsOfJesus());
            body = renderedBody(3);
            QTRY_VERIFY(colorAt(document(body), "Truly") != red);
            QCOMPARE(caret(body, after), before);
        }
        // The preference persists and Settings lists it with its key.
        key(Qt::Key_J, Qt::AltModifier); QTRY_VERIFY(bible->wordsOfJesus());
        BibleBackend reopened; QVERIFY(reopened.wordsOfJesus());
        key(Qt::Key_Comma, Qt::ControlModifier); QTRY_VERIFY(object("settingsDialog")->property("opened").toBool());
        QVERIFY(object("settingsDialog")->setProperty("section", 1)); // Show
        QVERIFY(item("settingwordsOfJesus") && item("settingwordsOfJesus")->isVisible());
        QVERIFY(!item("settingwordsOfJesusNote")->isVisible());
    }
    // Re-import is offered only while AO's catalog lists another revision of
    // the installed text: re-importing it settles the offer.
    void reimportFromCatalog() {
        catalog->entries = {QVariantMap{{"id","study"},{"name","Study fixture"},{"abbreviation","SF"},{"language","eng"},{"languageEnglishName","English"},{"url","https://example.invalid/study.zip"},
            {"detailsUrl","https://example.invalid"},{"copyright",""},{"description","A fixture edition."},{"year","2026"},
            {"license","Public domain"},{"size",1500000},{"features",QVariantList{}},{"sha256","revision-2"}}};
        emit catalog->changed();
        key(Qt::Key_V, Qt::ControlModifier); QTRY_VERIFY(object("versionDialog")->property("opened").toBool());
        QTRY_VERIFY(object("versionHints")->property("text").toString().contains("re-import"));
        QSignalSpy requests(catalog.get(), &MockCatalog::requested);
        key(Qt::Key_I, Qt::ControlModifier | Qt::ShiftModifier);
        QCOMPARE(requests.count(), 1); QCOMPARE(requests.first().first().toString(), QString("study"));
        QTRY_VERIFY(object("importGuide")->property("visible").toBool());
        catalog->finish(QUrl::fromLocalFile(revised));
        QTRY_VERIFY_WITH_TIMEOUT(!bible->busy(), 30000);
        QVERIFY2(bible->error().isEmpty(), qPrintable(bible->error()));
        QCOMPARE(bible->textSchema(), 7);
        QTRY_COMPARE(object("toast")->property("text").toString(), "Reimported " + bible->versionAbbreviation());
        QCOMPARE(bible->versions().first().toMap()["revision"].toString(), QString("revision-2"));
        // Add version stays open, the version's card marked; esc closes it.
        QVERIFY(object("importGuide")->property("opened").toBool()); QTRY_VERIFY(item("catalogInstalled:study") && item("catalogInstalled:study")->isVisible());
        key(Qt::Key_Escape); QTRY_VERIFY(!object("importGuide")->property("visible").toBool());
        QVERIFY(bible->navigate("John 3:16")); bible->selectVerses(16, 16); QCOMPARE(bible->noteText(), QString("Kept note"));
        key(Qt::Key_V, Qt::ControlModifier); QTRY_VERIFY(object("versionDialog")->property("opened").toBool());
        QTRY_VERIFY(item("versionEntry0"));
        QVERIFY(!object("versionHints")->property("text").toString().contains("re-import"));
        // Its key explains instead.
        key(Qt::Key_I, Qt::ControlModifier | Qt::ShiftModifier);
        QTRY_COMPARE(object("toast")->property("text").toString(), QString("AO Lab lists no other revision of this version"));
        QCOMPARE(requests.count(), 1);
    }
    // A version without words-of-Jesus marks: the switch is last, disabled,
    // and off whatever is stored; alt j explains instead of toggling.
    void wordsOfJesusUnsupported() {
        QVERIFY(!bible->hasWordsOfJesus());
        bible->setWordsOfJesus(true); QVERIFY(bible->wordsOfJesus());
        const int plays = sounds->playCount();
        key(Qt::Key_J, Qt::AltModifier);
        QTRY_COMPARE(object("toast")->property("text").toString(), "Words of Jesus are not marked in " + bible->versionAbbreviation());
        QCOMPARE(sounds->lastSound(), QString("error")); QVERIFY(sounds->playCount() > plays);
        QVERIFY(bible->wordsOfJesus());
        bible->setWordsOfJesus(false);
        key(Qt::Key_J, Qt::AltModifier); QVERIFY(!bible->wordsOfJesus());
        bible->setWordsOfJesus(true);
        key(Qt::Key_Comma, Qt::ControlModifier); QTRY_VERIFY(object("settingsDialog")->property("opened").toBool());
        QVERIFY(object("settingsDialog")->setProperty("section", 1)); // Show
        auto toggle = item("settingwordsOfJesus"); QVERIFY(toggle && toggle->isVisible());
        QVERIFY(!toggle->isEnabled()); QVERIFY(!toggle->property("checked").toBool());
        // Below Margin notes; the note why sits inside the toggle, right
        // under its title, which keeps the other titles' color.
        auto margin = item("settingmarginNotes"), title = item("settingwordsOfJesusLabel"), hint = item("settingwordsOfJesusNote");
        QVERIFY(hint->isVisible());
        // (This version predates schema 4, which could mark them: a re-import tells.)
        QCOMPARE(hint->property("text").toString(), QString("Words of Jesus are not marked in this version."));
        QVERIFY(toggle->isAncestorOf(hint));
        const auto content = toggle->parentItem();
        QVERIFY(toggle->mapToItem(content, QPointF()).y() > margin->mapToItem(content, QPointF()).y());
        const double gap = hint->mapToItem(toggle, QPointF()).y() - title->mapToItem(toggle, QPointF(0, title->height())).y();
        QVERIFY2(gap >= 0 && gap < 6, qPrintable(QString::number(gap)));
        QCOMPARE(hint->mapToItem(toggle, QPointF()).x(), title->mapToItem(toggle, QPointF()).x());
        QCOMPARE(title->property("color"), item("settingmarginNotesLabel")->property("color"));
        QCOMPARE(hint->property("color").value<QColor>(), qvariant_cast<QObject *>(engine->rootContext()->contextProperty("desktop"))->property("muted").value<QColor>());
        // Its switch is drawn muted: no fill, a faint outline and thumb, unlike an off switch.
        auto track = item("settingwordsOfJesusTrack"), offTrack = item("settingmarginNotesTrack");
        QCOMPARE(track->property("color").value<QColor>().alpha(), 0);
        QVERIFY(track->property("border").value<QObject *>()->property("color").value<QColor>() != offTrack->property("border").value<QObject *>()->property("color").value<QColor>());
        QVERIFY(item("settingwordsOfJesusThumb")->property("color").value<QColor>().alphaF() < 0.5);
        for (auto child : content->childItems()) {
            if (child == toggle || !child->isVisible() || child->metaObject()->indexOfProperty("catalogAction") < 0) continue;
            QVERIFY2(child->mapToItem(content, QPointF()).y() < toggle->mapToItem(content, QPointF()).y(), qPrintable(child->objectName()));
        }
        // Tab never lands on it; a click does nothing.
        for (int i = 0; i < 12; ++i) { key(Qt::Key_Tab); QVERIFY(!toggle->hasActiveFocus()); }
        QTest::mouseClick(window, Qt::LeftButton, Qt::NoModifier, toggle->mapToScene(QPointF(toggle->width() - 20, toggle->height() / 2)).toPoint());
        QCoreApplication::processEvents();
        QVERIFY(bible->wordsOfJesus()); QVERIFY(!toggle->property("checked").toBool());
    }
    // A version AO's catalog doesn't list has nothing to re-import from.
    void reimportNeedsACatalogRevision() {
        key(Qt::Key_V, Qt::ControlModifier); QTRY_VERIFY(object("versionDialog")->property("opened").toBool());
        QTRY_VERIFY(item("versionEntry0"));
        QVERIFY(!object("versionHints")->property("text").toString().contains("re-import"));
    }
private:
    bool studyOpen() const { return window->property("relatedOpen").toBool(); }
    // See also in the Margin: esc closes it, the reader taking the keyboard.
    void closeStudy() {
        key(Qt::Key_Escape); QTRY_VERIFY(!object("notesDrawer")->property("visible").toBool());
        QTRY_VERIFY(window->activeFocusItem() == item("readerSurface")); QVERIFY(!studyOpen());
        // The text has glided back to its place: what is clicked next is where it was found.
        QTRY_COMPARE(window->property("chromeDock").toDouble(), 0.0);
        QTRY_VERIFY(!object("marginSlide")->property("running").toBool());
    }
    // An open peek lies inside the window, its hints across the card's whole
    // width, each hint on one line at its own width (never squeezed).
    void verifyPeekFits() {
        auto card = object("peekCard"); QVERIFY(card);
        QTRY_VERIFY(card->property("opened").toBool());
        QCoreApplication::processEvents();
        const double x = card->property("x").toDouble(), y = card->property("y").toDouble();
        const double width = card->property("width").toDouble(), height = card->property("height").toDouble();
        QVERIFY2(y >= 0 && y + height <= window->height(), qPrintable(QString("card %1 + %2 in %3").arg(y).arg(height).arg(window->height())));
        QVERIFY(x >= 0 && x + width <= window->width());
        auto hints = item("peekHints"); QVERIFY(hints);
        QVERIFY2(hints->width() >= width - 2.5, qPrintable(QString("hints %1 wide in a card %2 wide").arg(hints->width()).arg(width)));
        int parts = 0;
        for (auto part : hints->childItems()) {
            if (!part->objectName().startsWith("peekHintsPart:")) continue;
            ++parts;
            QVERIFY2(qAbs(part->width() - part->implicitWidth()) < 0.5, qPrintable(part->objectName()));
            QVERIFY(part->y() + part->height() <= hints->height() + 0.5);
            for (auto label : part->childItems())
                if (label->metaObject()->indexOfProperty("lineCount") >= 0) QCOMPARE(label->property("lineCount").toInt(), 1);
        }
        QVERIFY(parts >= 3);
    }
    QObject *panel() const {
        for (auto *obj : window->findChildren<QObject *>()) if (obj->property("studyRows").isValid()) return obj;
        return nullptr;
    }
    int studyIndex() const { return object("studyList")->property("currentIndex").toInt(); }
    QVariantList rows() const { return value(panel()->property("studyRows")).toList(); }
    void openStudy() {
        call("readerFocus"); key(Qt::Key_S, Qt::ShiftModifier);
        QTRY_VERIFY(studyOpen());
    }
private slots:
    void compareAcrossVersions() {
        // A second edition with only John 1:1: John 3:16 is not in it.
        install(other); QCOMPARE(bible->versions().size(), 2);
        const QString otherId = bible->versionId(), studyId = bible->versions()[1].toMap()["id"].toString();
        // c: a card under the selection with each version's text, the one read first.
        navigate("John 1:1"); const auto anchor = verseScenePoint(1); key(Qt::Key_C);
        auto card = object("peekCard");
        QTRY_VERIFY(card->property("opened").toBool());
        // Its rows are made as the list lays out, after it opens.
        QTRY_VERIFY(object("peekRowText:1"));
        QCOMPARE(object("peekTitle")->property("text").toString(), QString("Compare · John 1:1 · 2 versions"));
        QCOMPARE(object("peekRowTitle:0")->property("text").toString(), bible->versionAbbreviation() + " · reading");
        QVERIFY(!object("peekRowTitle:0")->property("truncated").toBool()); // The column of names is as wide as its longest.
        QCOMPARE(object("peekRowText:0")->property("text").toString(), QString("Another edition."));
        QVERIFY(object("peekRowText:1")->property("plainText").toString().startsWith("In the beginning was the Word."));
        // The version read is plain; another's words it does not share are at
        // full ink, the rest (here its punctuation) muted.
        QVERIFY(!object("peekRowText:0")->property("marked").toBool());
        QVERIFY(object("peekRowText:1")->property("marked").toBool());
        QCOMPARE(object("peekRowText:1")->property("color").value<QColor>(), object("peekRowTitle:0")->property("color").value<QColor>());
        QVERIFY2(object("peekRowText:1")->property("text").toString().startsWith("<font color=\"" + object("peekRowText:0")->property("color").value<QColor>().name()
                 + "\">In</font> <font"), qPrintable(object("peekRowText:1")->property("text").toString()));
        QVERIFY(card->property("y").toDouble() > anchor.y()); // Under the passage, not over it.
        verifyPeekFits();
        // It starts on the other version; k and j step, never past the ends.
        QCOMPARE(card->property("currentRow").toInt(), 1);
        key(Qt::Key_K); QCOMPARE(card->property("currentRow").toInt(), 0);
        key(Qt::Key_K); QCOMPARE(card->property("currentRow").toInt(), 0);
        key(Qt::Key_J); QCOMPARE(card->property("currentRow").toInt(), 1);
        QVERIFY(object("peekHints")->property("plainText").toString().contains("enter switch"));
        QVERIFY(object("peekHints")->property("plainText").toString().contains("o beside"));
        // o opens the highlighted version beside, in a column here (the
        // window has room for one); not the one read here.
        {
            QSignalSpy beside(window, SIGNAL(besideRequested(QString)));
            const auto shown = [&] { return prop("columnsShown").toStringList(); };
            key(Qt::Key_K); key(Qt::Key_O); QVERIFY(card->property("opened").toBool()); QVERIFY(shown().isEmpty());
            key(Qt::Key_J); key(Qt::Key_O); QTRY_VERIFY(!card->property("visible").toBool());
            QCOMPARE(beside.count(), 0); QCOMPARE(shown(), QStringList{studyId});
            QCOMPARE(object("toast")->property("text").toString(), QString("Opened OSF beside"));
            // shift C, with one other version: beside already, it closes; again, it opens.
            call("readerFocus"); key(Qt::Key_C, Qt::ShiftModifier);
            QVERIFY(shown().isEmpty()); QCOMPARE(object("toast")->property("text").toString(), QString("Closed OSF"));
            key(Qt::Key_C, Qt::ShiftModifier); QCOMPARE(shown(), QStringList{studyId});
            QVERIFY(QMetaObject::invokeMethod(window, "runCommand", Q_ARG(QVariant, "closeColumns"))); QVERIFY(shown().isEmpty());
            QVERIFY(bible->savedColumns().isEmpty()); QCOMPARE(beside.count(), 0);
            QVERIFY(QMetaObject::invokeMethod(window, "runCommand", Q_ARG(QVariant, "closeColumns")));
            QVERIFY(object("toast")->property("text").toString().startsWith("No version is beside"));
            key(Qt::Key_C); QTRY_VERIFY(card->property("opened").toBool());
        }
        // y copies its quotation and closes; shift Y the plain text.
        QGuiApplication::clipboard()->clear();
        key(Qt::Key_Y); QTRY_VERIFY(!card->property("visible").toBool());
        QVERIFY(QGuiApplication::clipboard()->text().startsWith(QString::fromUtf8("“")));
        QVERIFY(QGuiApplication::clipboard()->text().contains("In the beginning was the Word."));
        QVERIFY(QGuiApplication::clipboard()->text().endsWith(QString::fromUtf8("— John 1:1")));
        key(Qt::Key_C); QTRY_VERIFY(card->property("opened").toBool());
        key(Qt::Key_Y, Qt::ShiftModifier); QTRY_VERIFY(!card->property("visible").toBool());
        QVERIFY(QGuiApplication::clipboard()->text().startsWith("In the beginning was the Word."));
        // A click chooses a row; enter switches to it at the same passage.
        key(Qt::Key_C); QTRY_VERIFY(card->property("opened").toBool());
        QTest::mouseClick(window, Qt::LeftButton, Qt::NoModifier, item("peekRow:0")->mapToScene(QPointF(20, 8)).toPoint());
        QCOMPARE(card->property("currentRow").toInt(), 0);
        key(Qt::Key_Return); QVERIFY(card->property("opened").toBool()); // Already reading it.
        key(Qt::Key_J); key(Qt::Key_Return); QTRY_VERIFY(!card->property("visible").toBool());
        QCOMPARE(bible->versionId(), studyId); QCOMPARE(bible->selectionReference(), QString("John 1:1"));
        // Versions (ctrl v) switches and manages versions; how each reads the
        // selection is the card's alone.
        key(Qt::Key_V, Qt::ControlModifier);
        QTRY_VERIFY(object("versionDialog")->property("opened").toBool());
        QCOMPARE(object("versionTitle")->property("text").toString(), QString("Versions"));
        QVERIFY(!object("versionText:" + otherId));
        key(Qt::Key_Escape); QTRY_VERIFY(!object("versionDialog")->property("visible").toBool());
        // In the card, a version without the passage says so and copies nothing.
        navigate("John 3:16"); call("readerFocus"); key(Qt::Key_C); QTRY_VERIFY(card->property("opened").toBool());
        QTRY_VERIFY(object("peekRowText:1"));
        int missing = -1;
        for (int i = 0; i < 2; ++i) if (object("peekRowText:" + QString::number(i))->property("plainText").toString() == "Not in this version") missing = i;
        QVERIFY(missing >= 0);
        card->setProperty("currentRow", missing); window->setProperty("compareRow", missing);
        key(Qt::Key_Y); QVERIFY(card->property("opened").toBool()); QVERIFY(object("toast")->property("text").toString().startsWith("Not in "));
        key(Qt::Key_Escape); QTRY_VERIFY(!card->property("visible").toBool());
        // A selection below the view: the card opens over the bottom of the
        // passage instead, all of it in the window once its rows are laid out.
        bible->selectVerses(36, 36); call("readerFocus"); key(Qt::Key_C);
        verifyPeekFits();
        QVERIFY(card->property("y").toDouble() + card->property("height").toDouble() < window->height() - 24);
        key(Qt::Key_Escape); QTRY_VERIFY(!card->property("visible").toBool());
        // Hints squeezed to nothing (as a reader's screenshot once showed them,
        // a column of single letters) stay one line: the first keeps its
        // width, and the ones that do not fit are left out, never wrapped.
        call("readerFocus"); key(Qt::Key_C); QTRY_VERIFY(card->property("opened").toBool());
        const double hintsWidth = item("peekHints")->width(), hintsHeight = item("peekHints")->height();
        QVERIFY(hintsWidth > 400);
        const double firstWidth = item("peekHintsPart:switch")->width();
        item("peekHints")->setWidth(1);
        QCoreApplication::processEvents();
        QCOMPARE(item("peekHints")->implicitHeight(), hintsHeight);
        QCOMPARE(item("peekHintsPart:switch")->width(), firstWidth);
        QVERIFY(item("peekHintsPart:switch")->isVisible()); QTRY_VERIFY(!item("peekHintsPart:copy")->isVisible());
        item("peekHints")->setWidth(hintsWidth);
        QTRY_VERIFY(item("peekHintsPart:copy")->isVisible());
        verifyPeekFits();
        key(Qt::Key_Escape); QTRY_VERIFY(!card->property("visible").toBool());
        // Without a selection there is nothing to compare: c says why.
        bible->clearSelection(); call("readerFocus"); key(Qt::Key_C);
        QVERIFY(!card->property("visible").toBool());
        QCOMPARE(object("toast")->property("text").toString(), QString("Select a verse first"));
    }
    // Commentary in the Margin: none yet, it offers the library, where enter
    // installs one from AO Lab; then it shows the chapter read (its
    // introduction, and each entry under its verses), the entry on the
    // cursor's verse named in the accent; h l turn to another commentary.
    void commentaryPanelAndItsLibrary() {
        StudyFixture::commentary(ao); StudyFixture::commentary(ao, "tyndale");
        // (Matthew Henry's entry on John 3:1-15 runs to more than a screen, as his do.)
        for (auto it = ao.bodies.begin(); it != ao.bodies.end(); ++it) {
            if (it.key().startsWith("/api/c/tyndale/")) it.value().replace("On the love of God", "Notes on the love of God");
            else if (it.key() == "/api/c/matthew-henry/JHN/3.json")
                it.value().replace("On Nicodemus, from verse 1 to 15.", QByteArray("On Nicodemus, from verse 1 to 15. ").repeated(160).trimmed());
        }
        const auto toast = [&] { return object("toast")->property("text").toString(); };
        const auto sections = [&] { return value(object("commentaryUi")->property("sections")).toList(); };
        // The commentary read, then the chapter: one quiet line for the only one, and
        // a tab each where there are others (the line then names the chapter alone).
        const auto subtitle = [&] {
            auto choice = item("commentaryChoice");
            const QString line = object("commentarySubtitle")->property("text").toString();
            if (!choice || !choice->isVisible()) return line;
            return value(choice->property("labels")).toList().value(choice->property("currentIndex").toInt()).toString() + QStringLiteral(" \u00b7 ") + line;
        };
        navigate("John 3:16");
        // shift I: the panel, with nothing to read yet and a way to add it.
        key(Qt::Key_I, Qt::ShiftModifier);
        QTRY_VERIFY(prop("commentaryOpen").toBool()); QTRY_VERIFY(object("notesDrawer")->property("opened").toBool());
        QCOMPARE(object("commentaryTitle")->property("emphasized").toBool(), true);
        QTRY_VERIFY(item("commentaryEmptyAdd") && item("commentaryEmptyAdd")->isVisible());
        QVERIFY(object("commentaryEmptyText")->property("text").toString().startsWith("No commentary yet"));
        QVERIFY(sections().isEmpty()); QCOMPARE(subtitle(), QString("John 3"));
        QTRY_VERIFY(item("commentaryEmptyAdd")->hasActiveFocus());
        // ctrl i (or the button): the library, the words first, then the commentaries to begin with;
        // its search has the keyboard, and the arrows choose a row.
        key(Qt::Key_I, Qt::ControlModifier);
        auto dialog = object("studyDialog"); auto list = object("studyLibraryList"); auto search = item("studyLibrarySearch");
        QTRY_VERIFY(dialog->property("opened").toBool()); QTRY_VERIFY(search->hasActiveFocus());
        const int all = list->property("count").toInt();
        QVERIFY(all > 15); QCOMPARE(list->property("currentIndex").toInt(), 0);
        QTRY_VERIFY(item("studyRow:" + StudyLibrary::wordsId())); QTRY_VERIFY(item("studyRow:matthew-henry"));
        QCOMPARE(object("studyRowState:matthew-henry")->property("text").toString(), QString());
        key(Qt::Key_Up); QCOMPARE(list->property("currentIndex").toInt(), 0);
        key(Qt::Key_Down); QCOMPARE(list->property("currentIndex").toInt(), 1);
        QCOMPARE(object("studyDialogHints")->property("plainText").toString(), QString("enter install    F1 more"));
        // A click chooses a row too, the search keeping the keyboard.
        {
            auto row = item("studyRow:" + StudyLibrary::wordsId());
            QTest::mouseClick(window, Qt::LeftButton, Qt::NoModifier, row->mapToScene(QPointF(40, row->height() / 2)).toPoint());
            QTRY_COMPARE(list->property("currentIndex").toInt(), 0); QVERIFY(search->hasActiveFocus());
        }
        // Typing searches them, as Add version does: by name, ID, or what one says of itself, from the first found.
        const auto found = [&] {
            QStringList ids;
            for (const auto &entry : value(window->property("studyShown")).toList()) ids << entry.toMap()["id"].toString();
            return ids;
        };
        type("jk"); QCOMPARE(search->property("text").toString(), QString("jk"));
        QTRY_COMPARE(list->property("count").toInt(), 0); QVERIFY(item("studyLibraryEmpty")->isVisible());
        QCOMPARE(object("studyLibraryEmpty")->property("text").toString(), QString("No matching commentaries"));
        key(Qt::Key_A, Qt::ControlModifier); type("gill");
        QTRY_COMPARE(found(), QStringList{"john-gill"}); QVERIFY(!item("studyLibraryEmpty")->isVisible());
        key(Qt::Key_A, Qt::ControlModifier); type("interlinear");
        QTRY_COMPARE(found(), QStringList{StudyLibrary::wordsId()});
        key(Qt::Key_A, Qt::ControlModifier); type("HENRY");
        QTRY_COMPARE(found(), QStringList{"matthew-henry"}); QCOMPARE(list->property("currentIndex").toInt(), 0);
        // delete is the text's while it has some after the caret; at its end, on one not installed, it says so. enter installs it.
        key(Qt::Key_Home); key(Qt::Key_Delete); QCOMPARE(search->property("text").toString(), QString("ENRY"));
        QTRY_COMPARE(found(), QStringList{"matthew-henry"});
        key(Qt::Key_End);
        key(Qt::Key_Delete); QCOMPARE(toast(), QString("Matthew Henry is not installed")); QCOMPARE(search->property("text").toString(), QString("ENRY"));
        key(Qt::Key_Return);
        QTRY_VERIFY(!study()->busy()); QVERIFY2(study()->error().isEmpty(), qPrintable(study()->error()));
        QTRY_COMPARE(toast(), QString("Installed Matthew Henry"));
        QTRY_COMPARE(object("studyRowState:matthew-henry")->property("text").toString(), QString("Installed"));
        QCOMPARE(object("studyDialogHints")->property("plainText").toString(), QString("enter download again    F1 more"));
        // A row's menu: Download again, Remove.
        {
            auto more = item("studyRowMore:matthew-henry"); auto menu = object("contextMenu"); QVERIFY(more);
            QTest::mouseClick(window, Qt::LeftButton, Qt::NoModifier, more->mapToScene(QPointF(more->width() / 2, more->height() / 2)).toPoint());
            QTRY_VERIFY(menu->property("visible").toBool());
            QStringList texts;
            for (const auto &entry : value(menu->property("layout")).toList()) if (!entry.toMap()["separator"].toBool()) texts << entry.toMap()["text"].toString();
            QCOMPARE(texts, QStringList({"Download again", "Remove"}));
            key(Qt::Key_Escape); QTRY_VERIFY(!menu->property("visible").toBool());
        }
        // esc: back in the panel, which now reads the chapter, at the entry on the verse read.
        key(Qt::Key_Escape); QTRY_VERIFY(!dialog->property("visible").toBool());
        QTRY_COMPARE(sections().size(), 4); QTRY_VERIFY(item("commentaryList")->hasActiveFocus());
        QCOMPARE(subtitle(), QStringLiteral("Matthew Henry \u00b7 John 3"));
        QCOMPARE(sections()[0].toMap()["kind"].toString(), QString("chapter"));
        QCOMPARE(object("commentarySectionTitle:0")->property("text").toString(), QStringLiteral("John 3 \u00b7 introduction"));
        QStringList titles;
        for (const auto &section : sections()) titles << section.toMap()["title"].toString();
        QCOMPARE(titles, QStringList({"John 3", QStringLiteral("John 3:1\u201315"), QStringLiteral("John 3:16\u201321"), QStringLiteral("John 3:22\u201336")}));
        QCOMPARE(object("commentaryUi")->property("cursorSection").toInt(), 2);
        const QColor accent = desktop->property("accent").value<QColor>();
        QCOMPARE(object("commentarySectionTitle:2")->property("color").value<QColor>(), accent);
        QVERIFY(object("commentarySectionTitle:1")->property("color").value<QColor>() != accent);
        QCOMPARE(object("commentarySectionText:2")->property("text").toString(), QString("On the love of God (see Rom 5:8)."));
        QVERIFY(object("commentaryHints")->property("plainText").toString().startsWith("enter select    y copy    d desk"));
        // With the keyboard here it is a list: the entry on the verse read is the current one, marked.
        auto commentary = object("commentaryUi"); auto entries = item("commentaryList");
        const auto current = [&] { return commentary->property("currentSection").toInt(); };
        const auto marked = [&](int index) { auto ground = item(QString("commentarySectionGround:%1").arg(index)); return ground && ground->property("current").toBool(); };
        QTRY_COMPARE(current(), 2); QTRY_VERIFY(marked(2)); QVERIFY(!marked(1));
        // y copies it, naming where it is from; d quotes it on the Desk under its source, an undo step as a passage's is.
        QGuiApplication::clipboard()->clear();
        key(Qt::Key_Y);
        QCOMPARE(QGuiApplication::clipboard()->text(), QStringLiteral("John 3:16\u201321 \u00b7 Matthew Henry Bible Commentary\n\nOn the love of God (see Rom 5:8)."));
        key(Qt::Key_D); QCOMPARE(toast(), QStringLiteral("Matthew Henry Bible Commentary on John 3:16\u201321 added to the Desk"));
        QCOMPARE(bible->deskPage(), QStringLiteral("> On the love of God (see Rom 5:8).\n>\n> \u2014 Matthew Henry Bible Commentary on John 3:16\u201321\n"));
        QVERIFY(bible->canUndo()); QVERIFY(bible->undo()); QVERIFY(bible->deskPage().isEmpty());
        // j k and the arrows step through the entries, the view scrolling only as far as it must
        // to show the one stepped to, as Marks' and See also's do: not at all between two in sight.
        {
            const double at = entries->property("contentY").toDouble();
            const auto inSight = [&](int index) {
                auto entry = item(QString("commentarySection:%1").arg(index));
                const double top = entry ? entry->mapToItem(entries, QPointF()).y() : -1;
                return entry && top >= -0.5 && top + entry->height() <= entries->height() + 0.5;
            };
            QVERIFY(inSight(2)); QVERIFY(inSight(3));
            key(Qt::Key_J); QCOMPARE(current(), 3); QTRY_VERIFY(marked(3)); QVERIFY(!marked(2));
            QCOMPARE(entries->property("contentY").toDouble(), at);
            key(Qt::Key_Down); QCOMPARE(current(), 3);
            key(Qt::Key_K); QCOMPARE(current(), 2); QCOMPARE(entries->property("contentY").toDouble(), at);
            // One longer than the view is read from its start.
            key(Qt::Key_Up); QCOMPARE(current(), 1);
            auto entry = item("commentarySection:1"); QVERIFY(entry);
            QTRY_VERIFY(qAbs(entry->mapToItem(entries, QPointF()).y()) < 1); QVERIFY(entry->height() > entries->height());
            // And one out of sight below comes in at the view's end, no further.
            key(Qt::Key_J); QCOMPARE(current(), 2); QTRY_VERIFY(inSight(2));
            auto next = item("commentarySection:2");
            QVERIFY2(qAbs(next->mapToItem(entries, QPointF()).y() + next->height() - entries->height()) < 1,
                     qPrintable(QString("entry at %1, %2 tall, in a view %3 tall").arg(next->mapToItem(entries, QPointF()).y()).arg(next->height()).arg(entries->height())));
        }
        // gg, shift G, home, and end reach the ends.
        key(Qt::Key_G); key(Qt::Key_G); QCOMPARE(current(), 0); QCOMPARE(entries->property("contentY").toDouble(), entries->property("originY").toDouble());
        // (The last, far below an entry screens long, comes in whole at the end of what there is to read.)
        const auto atEnd = [&] {
            auto last = item("commentarySection:3");
            return last && qAbs(last->mapToItem(entries, QPointF()).y() + last->height() - entries->height()) < 1
                && qAbs(entries->property("contentY").toDouble() + entries->height() - entries->property("originY").toDouble() - entries->property("contentHeight").toDouble()) < 1;
        };
        key(Qt::Key_G, Qt::ShiftModifier); QCOMPARE(current(), 3); QTRY_VERIFY(atEnd());
        key(Qt::Key_Home); QCOMPARE(current(), 0); QCOMPARE(entries->property("contentY").toDouble(), entries->property("originY").toDouble());
        key(Qt::Key_End); QCOMPARE(current(), 3); QTRY_VERIFY(atEnd()); key(Qt::Key_Home);
        // enter on an introduction selects nothing; y copies it.
        key(Qt::Key_Return); QCOMPARE(toast(), QString("No verse to select for this section")); QCOMPARE(bible->cursorVerse(), 16);
        key(Qt::Key_Y);
        QCOMPARE(QGuiApplication::clipboard()->text(), QStringLiteral("John 3 \u00b7 Matthew Henry Bible Commentary\n\nThe fixture's John 3: a ruler by night."));
        // The page keys scroll the text of an entry longer than the view; one scrolled out of sight
        // is the current one no longer: the one at the top is.
        {
            const double top = entries->property("contentY").toDouble();
            key(Qt::Key_D, Qt::ControlModifier); QVERIFY(entries->property("contentY").toDouble() > top);
            key(Qt::Key_PageDown); QTRY_COMPARE(current(), 1); QVERIFY(marked(1));
            key(Qt::Key_F, Qt::ControlModifier); QCOMPARE(current(), 1);
            const double down = entries->property("contentY").toDouble();
            key(Qt::Key_U, Qt::ControlModifier); QVERIFY(entries->property("contentY").toDouble() < down);
            key(Qt::Key_B, Qt::ControlModifier); key(Qt::Key_PageUp); key(Qt::Key_PageUp); key(Qt::Key_PageUp);
            QCOMPARE(entries->property("contentY").toDouble(), top); QCOMPARE(current(), 1);
        }
        // A click makes an entry the current one; its ⋯ and the menu key open its menu: Select, Copy, Add to Desk.
        {
            auto menu = object("contextMenu"); auto text = item("commentarySectionText:0"); QVERIFY(text);
            QTest::mouseClick(window, Qt::LeftButton, Qt::NoModifier, text->mapToScene(QPointF(20, 8)).toPoint());
            QTRY_COMPARE(current(), 0); QTRY_VERIFY(marked(0)); QTRY_VERIFY(entries->hasActiveFocus());
            const auto ids = [&] {
                QStringList found;
                for (const auto &entry : value(menu->property("layout")).toList()) if (!entry.toMap()["separator"].toBool()) found << entry.toMap()["id"].toString();
                return found;
            };
            auto more = item("commentarySectionMore:0"); QVERIFY(more && more->isVisible());
            QTest::mouseClick(window, Qt::LeftButton, Qt::NoModifier, more->mapToScene(QPointF(more->width() / 2, more->height() / 2)).toPoint());
            QTRY_VERIFY(menu->property("visible").toBool()); QCOMPARE(ids(), QStringList({"select", "copy", "desk"}));
            key(Qt::Key_Escape); QTRY_VERIFY(!menu->property("visible").toBool()); QTRY_VERIFY(entries->hasActiveFocus());
            key(Qt::Key_Menu); QTRY_VERIFY(menu->property("visible").toBool()); QCOMPARE(ids(), QStringList({"select", "copy", "desk"}));
            key(Qt::Key_Escape); QTRY_VERIFY(!menu->property("visible").toBool());
        }
        // An entry's right click: its menu too; Select takes the reader to its first verse.
        {
            key(Qt::Key_End); QCOMPARE(current(), 3);
            auto text = item("commentarySectionText:3"); auto menu = object("contextMenu"); QVERIFY(text);
            QTest::mouseClick(window, Qt::RightButton, Qt::NoModifier, text->mapToScene(QPointF(20, 8)).toPoint());
            QTRY_VERIFY(menu->property("visible").toBool());
            QVERIFY(QMetaObject::invokeMethod(menu, "triggerId", Q_ARG(QVariant, QString("select"))));
            QTRY_COMPARE(bible->cursorVerse(), 22); QTRY_COMPARE(object("commentaryUi")->property("cursorSection").toInt(), 3);
        }
        // Selecting gave the reader the keyboard; reading on, the panel follows, chapter by chapter.
        QTRY_VERIFY(item("readerSurface")->hasActiveFocus());
        QVERIFY(object("commentaryHints")->property("plainText").toString().contains("keys here"));
        navigate("John 3:2"); QTRY_COMPARE(object("commentaryUi")->property("cursorSection").toInt(), 1);
        // A book's first chapter opens with the book's introduction; a chapter it has nothing on says so.
        navigate("John 1:1"); QTRY_COMPARE(sections().size(), 2);
        QCOMPARE(sections()[0].toMap()["kind"].toString(), QString("book")); QCOMPARE(sections()[0].toMap()["text"].toString(), QString("An original introduction to John."));
        QCOMPARE(sections()[1].toMap()["title"].toString(), QStringLiteral("John 1:1\u201336"));
        navigate("John 2:1"); QTRY_VERIFY(sections().isEmpty());
        QTRY_COMPARE(object("commentaryEmptyText")->property("text").toString(), QString("Matthew Henry has nothing on John 2."));
        QVERIFY(!item("commentaryEmptyAdd")->isVisible());
        // With one commentary there is none to turn to.
        navigate("John 3:16"); key(Qt::Key_I, Qt::ShiftModifier); QTRY_VERIFY(item("commentaryList")->hasActiveFocus());
        key(Qt::Key_L); QCOMPARE(toast(), QString("Only Matthew Henry is installed"));
        // A second one (the header's Add…): l and h turn between them, and the one read is remembered.
        {
            auto add = item("commentaryAdd"); QVERIFY(add);
            QTest::mouseClick(window, Qt::LeftButton, Qt::NoModifier, add->mapToScene(QPointF(add->width() / 2, add->height() / 2)).toPoint());
            QTRY_VERIFY(dialog->property("opened").toBool());
            // (Its search begins empty each time.)
            QTRY_VERIFY(search->hasActiveFocus()); QCOMPARE(search->property("text").toString(), QString()); QCOMPARE(list->property("count").toInt(), all);
            type("tyndale"); QTRY_COMPARE(found(), QStringList{"tyndale"});
            key(Qt::Key_Return); QTRY_VERIFY(!study()->busy()); QTRY_COMPARE(toast(), QString("Installed Tyndale Notes"));
            key(Qt::Key_Escape); QTRY_VERIFY(!dialog->property("visible").toBool());
        }
        QTRY_VERIFY(item("commentaryList")->hasActiveFocus());
        QTRY_COMPARE(subtitle(), QStringLiteral("Matthew Henry \u00b7 John 3"));
        QVERIFY(object("commentaryHints")->property("plainText").toString().startsWith("h l commentary    enter select    y copy"));
        key(Qt::Key_L); QTRY_COMPARE(subtitle(), QStringLiteral("Tyndale Notes \u00b7 John 3"));
        QTRY_COMPARE(object("commentarySectionText:2")->property("text").toString(), QString("Notes on the love of God (see Rom 5:8)."));
        QCOMPARE(bible->savedCommentary(), QString("tyndale"));
        key(Qt::Key_L); QTRY_COMPARE(subtitle(), QStringLiteral("Matthew Henry \u00b7 John 3"));
        // With more than one, each is a tab: a click there turns to it, the keyboard staying in the panel.
        {
            auto choice = item("commentaryChoice"); QVERIFY(choice && choice->isVisible());
            QCOMPARE(value(choice->property("labels")).toStringList(), QStringList({"Matthew Henry", "Tyndale Notes"}));
            QCOMPARE(choice->property("currentIndex").toInt(), 0);
            QCOMPARE(object("commentarySubtitle")->property("text").toString(), QString("John 3"));
            auto tab = item("commentaryTab:tyndale"); QVERIFY(tab && tab->isVisible());
            QTest::mouseClick(window, Qt::LeftButton, Qt::NoModifier, tab->mapToScene(QPointF(tab->width() / 2, tab->height() / 2)).toPoint());
            QTRY_COMPARE(subtitle(), QStringLiteral("Tyndale Notes \u00b7 John 3")); QCOMPARE(bible->savedCommentary(), QString("tyndale"));
            QCOMPARE(choice->property("currentIndex").toInt(), 1);
            QVERIFY(item("commentaryList")->hasActiveFocus());
        }
        key(Qt::Key_L); QTRY_COMPARE(subtitle(), QStringLiteral("Matthew Henry \u00b7 John 3"));
        key(Qt::Key_H); QTRY_COMPARE(subtitle(), QStringLiteral("Tyndale Notes \u00b7 John 3"));
        // Removed in the library (delete): the panel reads the one that is left.
        key(Qt::Key_I, Qt::ControlModifier); QTRY_VERIFY(dialog->property("opened").toBool());
        {
            const auto entries = value(window->property("studyEntries")).toList();
            int at = -1;
            for (int i = 0; i < entries.size(); ++i) if (entries[i].toMap()["id"].toString() == "tyndale") at = i;
            list->setProperty("currentIndex", at);
        }
        key(Qt::Key_Delete); QCOMPARE(toast(), QString("Removed Tyndale Notes"));
        QCOMPARE(study()->commentaries().size(), 1);
        key(Qt::Key_Escape); QTRY_VERIFY(!dialog->property("visible").toBool());
        QTRY_COMPARE(subtitle(), QStringLiteral("Matthew Henry \u00b7 John 3"));
        // (The only one left: its name in the line, no tabs.)
        QVERIFY(!item("commentaryChoice")->isVisible()); QCOMPARE(object("commentarySubtitle")->property("text").toString(), QStringLiteral("Matthew Henry \u00b7 John 3"));
        // A download that fails says why in the library, and leaves nothing.
        ao.bodies.remove("/api/c/john-gill/books.json");
        QVERIFY(QMetaObject::invokeMethod(window, "runCommand", Q_ARG(QVariant, "studyLibrary"))); QTRY_VERIFY(dialog->property("opened").toBool());
        {
            const auto entries = value(window->property("studyEntries")).toList();
            for (int i = 0; i < entries.size(); ++i) if (entries[i].toMap()["id"].toString() == "john-gill") list->setProperty("currentIndex", i);
        }
        key(Qt::Key_Return); QTRY_VERIFY(!study()->busy());
        QTRY_VERIFY(item("studyDialogError")->isVisible());
        QCOMPARE(object("studyDialogError")->property("text").toString(), QString("Download failed (HTTP 404)."));
        key(Qt::Key_Escape); QTRY_VERIFY(!dialog->property("visible").toBool()); QVERIFY(study()->error().isEmpty());
        // esc closes the panel, the reader taking the keyboard; its tab and footer button open it too.
        key(Qt::Key_Escape); QTRY_VERIFY(!object("notesDrawer")->property("visible").toBool());
        QTRY_VERIFY(item("readerSurface")->hasActiveFocus());
        // Opened from the reader (Commands), the library has the keys: the
        // arrows choose in it and letters search it, never moving the text behind it.
        {
            const int verse = bible->cursorVerse();
            QVERIFY(QMetaObject::invokeMethod(window, "runCommand", Q_ARG(QVariant, "studyLibrary"))); QTRY_VERIFY(dialog->property("opened").toBool());
            QTRY_VERIFY(search->hasActiveFocus()); QCOMPARE(search->property("text").toString(), QString());
            const int row = list->property("currentIndex").toInt();
            key(Qt::Key_Down); QCOMPARE(list->property("currentIndex").toInt(), row + 1);
            key(Qt::Key_Down); QCOMPARE(list->property("currentIndex").toInt(), row + 2);
            key(Qt::Key_Up); key(Qt::Key_Up); QCOMPARE(list->property("currentIndex").toInt(), row);
            type("jk"); QCOMPARE(search->property("text").toString(), QString("jk"));
            QCOMPARE(bible->cursorVerse(), verse); QVERIFY(prop("modalOpen").toBool());
            key(Qt::Key_Escape); QTRY_VERIFY(!dialog->property("visible").toBool()); QTRY_VERIFY(item("readerSurface")->hasActiveFocus());
        }
        // shift I with the panel closed and a commentary to read: the keyboard is in its
        // list as it opens, on the entry for the verse read, and its keys act at once.
        {
            QVERIFY(!object("notesDrawer")->property("visible").toBool());
            navigate("John 3:16"); key(Qt::Key_I, Qt::ShiftModifier);
            QTRY_VERIFY(prop("commentaryOpen").toBool()); QTRY_VERIFY(object("notesDrawer")->property("opened").toBool());
            QTRY_COMPARE(sections().size(), 4); QTRY_COMPARE(current(), 2);
            QTRY_VERIFY2(entries->hasActiveFocus(), qPrintable(window->activeFocusItem() ? window->activeFocusItem()->objectName() + " " + window->activeFocusItem()->metaObject()->className() : QString("nothing")));
            QTRY_VERIFY(marked(2));
            key(Qt::Key_J); QCOMPARE(current(), 3); key(Qt::Key_K); QCOMPARE(current(), 2);
            key(Qt::Key_Down); QCOMPARE(current(), 3); key(Qt::Key_Up); QCOMPARE(current(), 2);
            QGuiApplication::clipboard()->clear(); key(Qt::Key_Y);
            QCOMPARE(QGuiApplication::clipboard()->text(), QStringLiteral("John 3:16\u201321 \u00b7 Matthew Henry Bible Commentary\n\nOn the love of God (see Rom 5:8)."));
            // A chapter it has nothing on leaves the keyboard in the panel (h and l still turn to
            // another commentary), and the list has it again where there is something to read.
            // (The backend's own navigation: the helper's would hand the reader the keyboard.)
            QVERIFY(bible->navigate("John 2:1")); QTRY_VERIFY(sections().isEmpty()); QTRY_VERIFY(item("commentaryUi")->hasActiveFocus());
            key(Qt::Key_L); QCOMPARE(toast(), QString("Only Matthew Henry is installed"));
            QVERIFY(bible->navigate("John 3:16")); QTRY_COMPARE(sections().size(), 4); QTRY_VERIFY(entries->hasActiveFocus());
            QTRY_COMPARE(current(), 2); key(Qt::Key_J); QCOMPARE(current(), 3);
            key(Qt::Key_Escape); QTRY_VERIFY(!object("notesDrawer")->property("visible").toBool()); QTRY_VERIFY(item("readerSurface")->hasActiveFocus());
        }
        auto button = item("commentaryControl"); QVERIFY(button && button->isVisible());
        QTest::mouseClick(window, Qt::LeftButton, Qt::NoModifier, button->mapToScene(QPointF(button->width() / 2, button->height() / 2)).toPoint());
        QTRY_VERIFY(prop("commentaryOpen").toBool());
        // However it opens (its footer button, another panel's tab key, its tab), its list has the keys.
        QTRY_VERIFY(entries->hasActiveFocus()); QTRY_COMPARE(current(), 2); key(Qt::Key_J); QCOMPARE(current(), 3);
        key(Qt::Key_Tab); QTRY_VERIFY(prop("deskOpen").toBool());
        key(Qt::Key_Tab, Qt::ShiftModifier); QTRY_VERIFY(prop("commentaryOpen").toBool());
        QTRY_VERIFY(entries->hasActiveFocus()); QTRY_COMPARE(sections().size(), 4); key(Qt::Key_Home); QCOMPARE(current(), 0); key(Qt::Key_J); QCOMPARE(current(), 1);
        {
            key(Qt::Key_D, Qt::ShiftModifier); QTRY_VERIFY(prop("deskOpen").toBool());
            auto tab = item("deskHeaderTab:commentary"); QVERIFY(tab && tab->isVisible());
            QTest::mouseClick(window, Qt::LeftButton, Qt::NoModifier, tab->mapToScene(QPointF(tab->width() / 2, tab->height() / 2)).toPoint());
            QTRY_VERIFY(prop("commentaryOpen").toBool()); QTRY_VERIFY(entries->hasActiveFocus());
            QTRY_COMPARE(sections().size(), 4); key(Qt::Key_End); QCOMPARE(current(), 3); key(Qt::Key_K); QCOMPARE(current(), 2);
        }
        // ctrl w hands the keyboard to the reader and back: j and k are the reader's, then the list's again.
        key(Qt::Key_W, Qt::ControlModifier); QTRY_VERIFY(item("readerSurface")->hasActiveFocus());
        { const int verse = bible->cursorVerse(); key(Qt::Key_J); QTRY_COMPARE(bible->cursorVerse(), verse + 1); }
        key(Qt::Key_W, Qt::ControlModifier); QTRY_VERIFY(entries->hasActiveFocus());
        { const int verse = bible->cursorVerse(), at = current(); key(Qt::Key_K); QCOMPARE(bible->cursorVerse(), verse); QCOMPARE(current(), at - 1); }
    }
    // s: the cursor verse's words in their own language, once the words are
    // installed; enter studies the highlighted one (its lexicon entry, then
    // the verses with it), enter there goes to a verse, backspace comes back.
    void wordsOfAVerseAndAWordsVerses() {
        StudyFixture::words(ao);
        const auto toast = [&] { return object("toast")->property("text").toString(); };
        auto card = object("peekCard"); auto dialog = object("studyDialog");
        const auto rows = [&] { return value(card->property("rows")).toList(); };
        navigate("John 3:16");
        // Without the words: the library opens at them, saying why; enter installs them.
        key(Qt::Key_S);
        QTRY_VERIFY(dialog->property("opened").toBool()); QCOMPARE(object("studyLibraryList")->property("currentIndex").toInt(), 0);
        QCOMPARE(toast(), QString("Install Original languages to see a verse's words")); QVERIFY(!card->property("visible").toBool());
        key(Qt::Key_Return); QTRY_VERIFY(!study()->busy()); QVERIFY2(study()->error().isEmpty(), qPrintable(study()->error()));
        QTRY_COMPARE(toast(), QStringLiteral("Installed Greek & Hebrew")); QVERIFY(study()->wordsInstalled());
        key(Qt::Key_Escape); QTRY_VERIFY(!dialog->property("visible").toBool());
        // s: a row a word, in the verse's own order.
        call("readerFocus"); key(Qt::Key_S);
        QTRY_VERIFY(card->property("opened").toBool());
        QCOMPARE(object("peekTitle")->property("text").toString(), QStringLiteral("Words \u00b7 John 3:16 \u00b7 Greek \u00b7 3"));
        QCOMPARE(rows().size(), 3); QCOMPARE(card->property("currentRow").toInt(), 0);
        QCOMPARE(rows()[0].toMap()["title"].toString(), QStringLiteral("so \u00b7 Adverb"));
        QVERIFY2(rows()[2].toMap()["text"].toString().startsWith(QStringLiteral("\u1f20\u03b3\u03ac\u03c0\u03b7\u03c3\u03b5\u03bd   \u0113gap\u0113sen\nG0025 \u1f00\u03b3\u03b1\u03c0\u03ac\u03c9 \u00b7 to love")),
                 qPrintable(rows()[2].toMap()["text"].toString()));
        QCOMPARE(object("peekHints")->property("plainText").toString(), QString("h l word    enter study    y copy    ? more"));
        // The words are a strip, a cell each (as written, as said, as translated),
        // with the current one's dictionary form and parsing in the line under it; h and l step too.
        QVERIFY(item("peekStrip")->isVisible()); QVERIFY(!item("peekRows")->isVisible());
        QVERIFY(item("peekRow:0") && item("peekRow:2"));
        QCOMPARE(item("peekRow:0")->y(), item("peekRow:1")->y()); QVERIFY(item("peekRow:1")->x() > item("peekRow:0")->x());
        QCOMPARE(object("peekWordGloss:0")->property("text").toString(), QString("so"));
        QVERIFY(object("peekWordDetail")->property("text").toString().contains("Adverb"));
        key(Qt::Key_L); QCOMPARE(card->property("currentRow").toInt(), 1);
        key(Qt::Key_H); QCOMPARE(card->property("currentRow").toInt(), 0);
        key(Qt::Key_K); QCOMPARE(card->property("currentRow").toInt(), 0);
        key(Qt::Key_J); key(Qt::Key_J); key(Qt::Key_J); QCOMPARE(card->property("currentRow").toInt(), 2);
        QVERIFY(object("peekWordDetail")->property("text").toString().contains("G0025"));
        // enter: the word studied; its lexicon entry first, then the verses with it as the version read has them.
        key(Qt::Key_Return);
        QTRY_COMPARE(object("peekTitle")->property("text").toString(), QStringLiteral("\u1f00\u03b3\u03b1\u03c0\u03ac\u03c9 \u00b7 2 verses"));
        QCOMPARE(rows().size(), 3); QCOMPARE(card->property("currentRow").toInt(), 0);
        QVERIFY(rows()[0].toMap()["title"].toString().startsWith(QStringLiteral("G0025 \u00b7 \u1f00\u03b3\u03b1\u03c0\u03ac\u03c9 (agapa\u014d) \u00b7 to love")));
        QVERIFY(rows()[0].toMap()["text"].toString().contains("to love"));
        QCOMPARE(rows()[1].toMap()["title"].toString(), QString("John 3:16")); QVERIFY(rows()[1].toMap()["text"].toString().startsWith("For God so loved"));
        QCOMPARE(rows()[2].toMap()["title"].toString(), QString("John 3:35"));
        QCOMPARE(object("peekHints")->property("plainText").toString(), QString("enter open    backspace words    y copy    ? more"));
        // backspace: the verse's words again, on the word left.
        key(Qt::Key_Backspace);
        QTRY_COMPARE(object("peekTitle")->property("text").toString(), QStringLiteral("Words \u00b7 John 3:16 \u00b7 Greek \u00b7 3"));
        QCOMPARE(card->property("currentRow").toInt(), 2);
        // y copies the word; enter on a verse of its study goes there, a jump back from which [ returns.
        QGuiApplication::clipboard()->clear();
        key(Qt::Key_Y); QTRY_VERIFY(!card->property("visible").toBool());
        QCOMPARE(QGuiApplication::clipboard()->text(), QStringLiteral("\u1f20\u03b3\u03ac\u03c0\u03b7\u03c3\u03b5\u03bd (\u0113gap\u0113sen) \u2014 loved \u00b7 G0025 \u1f00\u03b3\u03b1\u03c0\u03ac\u03c9, to love"));
        key(Qt::Key_S); QTRY_VERIFY(card->property("opened").toBool());
        key(Qt::Key_J); key(Qt::Key_J); key(Qt::Key_Return); QTRY_COMPARE(rows().size(), 3);
        key(Qt::Key_Return); QVERIFY(card->property("opened").toBool()); // The lexicon's entry is no verse.
        key(Qt::Key_J); key(Qt::Key_J); key(Qt::Key_Return);
        QTRY_VERIFY(!card->property("visible").toBool()); QTRY_COMPARE(bible->selectionReference(), QString("John 3:35"));
        QTRY_VERIFY(!prop("restoringPosition").toBool());
        key(Qt::Key_BracketLeft); QTRY_COMPARE(bible->selectionReference(), QString("John 3:16"));
        // A verse the interlinear has nothing for says so; nothing selected says to select.
        navigate("John 3:3"); key(Qt::Key_S); QVERIFY(!card->property("visible").toBool());
        QVERIFY2(toast().startsWith("No words for John 3:3"), qPrintable(toast()));
        // In character selection it opens at the word that the cursor is on, where the text is the
        // glosses word for word (John 3:36). "Original" is the third Greek word and "study" the first.
        const auto current = [&] { return rows()[card->property("currentRow").toInt()].toMap()["title"].toString(); };
        navigate("John 3:36"); key(Qt::Key_V); QTRY_VERIFY(prop("charMode").toBool());
        key(Qt::Key_S); QTRY_VERIFY(card->property("opened").toBool());
        QCOMPARE(card->property("currentRow").toInt(), 2); QVERIFY2(current().startsWith("Original"), qPrintable(current()));
        key(Qt::Key_Escape); QTRY_VERIFY(!card->property("visible").toBool()); QVERIFY(prop("charMode").toBool());
        key(Qt::Key_W); key(Qt::Key_S); QTRY_VERIFY(card->property("opened").toBool());
        QCOMPARE(card->property("currentRow").toInt(), 0); QVERIFY2(current().startsWith("study text"), qPrintable(current()));
        key(Qt::Key_Escape); QTRY_VERIFY(!card->property("visible").toBool()); QVERIFY(prop("charMode").toBool());
        key(Qt::Key_Escape); QTRY_VERIFY(!prop("charMode").toBool());
        // A text that is not the glosses word for word has no place for a word: John 3:16 has more
        // words than its three glosses. The peek opens at the first word, although the cursor is on
        // "For", which is the gloss of the second word.
        navigate("John 3:16"); key(Qt::Key_V); QTRY_VERIFY(prop("charMode").toBool());
        key(Qt::Key_S); QTRY_VERIFY(card->property("opened").toBool());
        QCOMPARE(card->property("currentRow").toInt(), 0); QVERIFY2(current().startsWith("so"), qPrintable(current()));
        key(Qt::Key_Escape); QTRY_VERIFY(!card->property("visible").toBool()); QVERIFY(prop("charMode").toBool());
        key(Qt::Key_Escape);
    }
    // Versions beside in columns of this window, while it has room: each
    // reads the chapter read with its own marks and follows the reading
    // line, the cursor's verse tinted in each; a click there selects in the
    // version read, which changes places with one it is switched to; and a
    // window without room folds them away.
    void besideColumns() {
        const auto edition = [&](const QString &id, int verses, const QString &text) {
            QJsonArray content;
            for (int v = 1; v <= verses; ++v) content.append(AoFixture::verse(v, {text.arg(v)}));
            const QString path = fixtures.filePath(id + ".json");
            QVERIFY(AoFixture::write(path, AoFixture::complete(id, {AoFixture::book("JHN", 1, {AoFixture::chapter(3, content)})}, id)));
            install(path);
        };
        edition("wide", 36, "A longer original wording of verse %1, which runs on for several lines of the column it is read in, and then for a few more, so that this version is the taller of the two.");
        edition("brief", 30, "Verse %1, briefly.");
        const auto read = [&](const QString &id) {
            QVERIFY(QMetaObject::invokeMethod(window, "switchVersion", Q_ARG(QVariant, id))); QCOMPARE(bible->versionId(), id);
            QTRY_VERIFY(!prop("restoringPosition").toBool());
        };
        read("study");
        window->resize(1500, 800); navigate("John 3:3");
        QSignalSpy beside(window, SIGNAL(besideRequested(QString)));
        auto card = object("peekCard");
        const auto shown = [&] { return prop("columnsShown").toStringList(); };
        const auto toast = [&] { return object("toast")->property("text").toString(); };
        // shift C's card, on a version's row.
        const auto choose = [&](const QString &id) {
            call("readerFocus"); key(Qt::Key_C, Qt::ShiftModifier);
            QTRY_VERIFY(card->property("opened").toBool());
            const auto rows = value(window->property("compareRows")).toList();
            int at = -1;
            for (int i = 0; i < rows.size(); ++i) if (rows[i].toMap()["versionId"].toString() == id) at = i;
            QVERIFY2(at >= 0, qPrintable(id));
            while (window->property("compareRow").toInt() < at) key(Qt::Key_Down);
            while (window->property("compareRow").toInt() > at) key(Qt::Key_Up);
        };
        // enter opens it in a column: no window, and it is remembered.
        choose("wide"); key(Qt::Key_Return); QTRY_VERIFY(!card->property("visible").toBool());
        QCOMPARE(shown(), QStringList{"wide"}); QCOMPARE(beside.count(), 0); QCOMPARE(toast(), QString("Opened wide beside"));
        QCOMPARE(bible->savedColumns(), QStringList{"wide"});
        QTRY_VERIFY(item("besideColumn:0") && value(item("besideColumn:0")->property("rows")).toList().size() == 36);
        auto column = item("besideColumn:0"); auto reader = object("columnReader:wide"); auto view = item("columnView:wide");
        QVERIFY(reader && view);
        QTRY_VERIFY(!reader->property("building").toBool());
        // Each column says which version it is at its top (the one read in the accent), a
        // hairline between them; once the cursor rests, the words of its verse that the two
        // word differently are underlined (tinted where the cursor is the underline).
        QCOMPARE(item("columnLabel")->property("text").toString(), bible->versionAbbreviation() + QStringLiteral(" \u00b7 reading"));
        QCOMPARE(item("columnLabel")->property("color").value<QColor>(), desktop->property("accent").value<QColor>());
        QCOMPARE(item("columnLabel:wide")->property("text").toString(), QString("wide"));
        QVERIFY(item("columnLabelStrip:wide")->mapToScene(QPointF()).y() <= item("reading")->mapToScene(QPointF()).y() + 1);
        {
            const auto differs = [&] { return value(prop("besideDiffers")).toMap(); };
            QTRY_VERIFY(!differs().value("wide").toList().isEmpty());
            QVERIFY(!differs().value("").toList().isEmpty());
            QObject *marks = nullptr;
            for (auto found : column->findChildren<QObject *>()) if (QString(found->metaObject()->className()).startsWith("DifferMarks")) marks = found;
            QVERIFY(marks);
            QTRY_VERIFY(!value(marks->property("rects")).toList().isEmpty());
            QVERIFY(!marks->property("tinted").toBool());
            QVERIFY(bible->setProperty("cursorStyle", "underline")); QTRY_VERIFY(marks->property("tinted").toBool());
            QVERIFY(bible->setProperty("cursorStyle", "tint"));
            // Another verse: they go at once, and come again for it.
            key(Qt::Key_J); QVERIFY(differs().isEmpty()); QTRY_VERIFY(!differs().value("wide").toList().isEmpty());
            key(Qt::Key_K); QTRY_COMPARE(bible->selectionReference(), QString("John 3:3"));
        }
        // The two texts are as wide, the column to the right of the text read; each header names its version.
        const double text = prop("columnTextWidth").toDouble();
        QVERIFY(text >= prop("columnMinText").toDouble());
        QCOMPARE(reader->property("width").toDouble(), text);
        QCOMPARE(item("readerColumn")->width(), text + prop("verseGutter").toDouble() + 9);
        QVERIFY(column->x() > item("readerColumn")->x() + item("readerColumn")->width() - 10);
        QVERIFY(column->x() + column->width() <= window->width());
        // (A version is named once, in the strip over its column: not over its chapter's title too.)
        QVERIFY(!object("chapterTitleVersion")); QVERIFY(!object("columnTitle:wideVersion"));
        // The outline and margin notes give their room up.
        QVERIFY(!prop("marginsAllowed").toBool());
        // The cursor's verse is tinted there too, and follows it.
        QCOMPARE(reader->property("tintedVerse").toInt(), 3);
        key(Qt::Key_J); QCOMPARE(bible->cursorVerse(), 4); QCOMPARE(reader->property("tintedVerse").toInt(), 4);
        // The reading line: both at their tops together, both at their ends
        // together (the column's text is the longer), and between in between.
        auto reading = item("reading");
        const auto columnEnd = [&] { return view->property("contentHeight").toDouble() - view->height(); };
        QVERIFY(columnEnd() > reading->property("contentHeight").toDouble() - reading->height());
        reading->setProperty("contentY", 0); QTRY_COMPARE(view->property("contentY").toDouble(), 0.0);
        reading->setProperty("contentY", reading->property("contentHeight").toDouble() - reading->height());
        QTRY_VERIFY2(qAbs(view->property("contentY").toDouble() - columnEnd()) <= 1,
                     qPrintable(QString("%1 of %2").arg(view->property("contentY").toDouble()).arg(columnEnd())));
        reading->setProperty("contentY", (reading->property("contentHeight").toDouble() - reading->height()) / 2);
        QTRY_VERIFY(view->property("contentY").toDouble() > 100 && view->property("contentY").toDouble() < columnEnd() - 100);
        // The verse at the line is the same in both, to within its own height.
        {
            const auto line = value(window->property("readingLine")).toMap();
            QVERIFY(line["verse"].toInt() > 3 && line["verse"].toInt() < 36); QCOMPARE(line["head"].toDouble(), 1.0);
            QVariant rect;
            QVERIFY(QMetaObject::invokeMethod(reader, "verseRect", Q_RETURN_ARG(QVariant, rect), Q_ARG(QVariant, line["verse"])));
            auto body = item("column:wide:blockBody"); QVERIFY(body);
            const double top = body->mapToItem(view, QPointF(0, rect.toRectF().y())).y(), at = line["share"].toDouble() * view->height();
            QVERIFY2(top <= at + 1 && top > at - 400, qPrintable(QString("verse %1 at %2, line at %3").arg(line["verse"].toInt()).arg(top).arg(at)));
        }
        // A click on a verse there selects it in the version read.
        reading->setProperty("contentY", 0); QTRY_COMPARE(view->property("contentY").toDouble(), 0.0);
        {
            QVariant rect;
            QVERIFY(QMetaObject::invokeMethod(reader, "verseRect", Q_RETURN_ARG(QVariant, rect), Q_ARG(QVariant, 2)));
            auto body = item("column:wide:blockBody");
            QTest::mouseClick(window, Qt::LeftButton, Qt::NoModifier, body->mapToScene(QPointF(60, rect.toRectF().y() + 6)).toPoint());
            QTRY_COMPARE(bible->cursorVerse(), 2); QCOMPARE(bible->versionId(), QString("study"));
        }
        // A mouse selection's bar keeps to the text it acts on, left of the
        // version beside; it is over the columns, whose text would show through it.
        {
            bible->selectVerses(20, 20); call("mouseSelected");
            auto bar = item("selectionBar"); QTRY_VERIFY(bar && bar->isVisible());
            const double edge = column->mapToScene(QPointF()).x();
            const auto at = [&] { return bar->mapRectToScene(bar->boundingRect()); };
            QVERIFY2(at().width() < edge, "the bar has no room in this window: the test needs a wider one");
            QVERIFY2(at().right() <= edge + 0.5, qPrintable(QString("the bar ends at %1, the column begins at %2").arg(at().right()).arg(edge)));
            const auto stack = item("readerSurface")->childItems();
            QVERIFY(stack.indexOf(item("selectionBarViewport")) > stack.indexOf(column));
            // Above the selection's first line, and there still as the text scrolls.
            QVERIFY(object("verseBody20"));
            const auto above = [&] { return verseScenePoint(20).y() - at().bottom(); };
            QTRY_COMPARE(above(), bar->property("gap").toDouble());
            reading->setProperty("contentY", reading->property("contentY").toDouble() + 30);
            QTRY_COMPARE(above(), bar->property("gap").toDouble());
            reading->setProperty("contentY", 0);
            key(Qt::Key_Escape); QTRY_VERIFY(!bar->isVisible());
        }
        // A second column, while there is room; the card says which are beside,
        // and starts on one that is not.
        choose("brief");
        {
            const auto rows = value(card->property("rows")).toList();
            int marked = 0;
            for (const auto &row : rows) marked += row.toMap()["title"].toString().contains(QString::fromUtf8(" · beside"));
            QCOMPARE(marked, 1);
        }
        key(Qt::Key_Return); QTRY_VERIFY(!card->property("visible").toBool());
        QCOMPARE(shown(), QStringList({"wide", "brief"})); QCOMPARE(bible->savedColumns(), QStringList({"wide", "brief"}));
        QTRY_VERIFY(item("besideColumn:1") && value(item("besideColumn:1")->property("rows")).toList().size() == 30);
        QCOMPARE(object("columnReader:brief")->property("width").toDouble(), prop("columnTextWidth").toDouble());
        QVERIFY(item("besideColumn:1")->x() >= column->x() + column->width() - 1);
        // A verse one of them lacks leaves it standing.
        navigate("John 3:36"); QCOMPARE(object("columnReader:brief")->property("tintedVerse").toInt(), 36);
        navigate("John 3:3");
        // enter on one beside already says so; delete closes its column.
        choose("wide"); key(Qt::Key_Return); QVERIFY(card->property("opened").toBool());
        QVERIFY2(toast().startsWith("wide is already beside"), qPrintable(toast()));
        key(Qt::Key_Delete); QTRY_VERIFY(!card->property("visible").toBool());
        QCOMPARE(shown(), QStringList{"brief"}); QCOMPARE(toast(), QString("Closed wide"));
        choose("wide"); key(Qt::Key_Delete); QVERIFY(card->property("opened").toBool()); QCOMPARE(toast(), QString("wide is not beside"));
        key(Qt::Key_Escape); QTRY_VERIFY(!card->property("visible").toBool());
        // Reading a version that is beside: the two change places.
        read("brief"); QCOMPARE(shown(), QStringList{"study"}); QCOMPARE(bible->savedColumns(), QStringList{"study"});
        QTRY_VERIFY(object("columnReader:study") && !object("columnReader:study")->property("building").toBool());
        QTRY_COMPARE(item("columnLabel")->property("text").toString(), QStringLiteral("brief \u00b7 reading"));
        // A footnote there is that version's: peeked at where it is, y copies it.
        {
            // (Its markers come a frame after its text.)
            const std::function<QQuickItem *(QQuickItem *)> marker = [&](QQuickItem *root) -> QQuickItem * {
                if (root->objectName().startsWith("column:study:blockInlineHit:footnote:footnote:3.")) return root;
                for (auto child : root->childItems()) if (auto found = marker(child)) return found;
                return nullptr;
            };
            QTRY_VERIFY(marker(window->contentItem()));
            auto mark = marker(window->contentItem());
            QTest::mouseClick(window, Qt::LeftButton, Qt::NoModifier, mark->mapToScene(QPointF(mark->width() / 2, mark->height() / 2)).toPoint());
            QTRY_VERIFY(card->property("opened").toBool());
            QVERIFY2(object("peekTitle")->property("text").toString().endsWith(QString::fromUtf8("John 3:3 · OSF")), qPrintable(object("peekTitle")->property("text").toString()));
            QCOMPARE(object("peekBody")->property("text").toString(), QString("3:3 Or from above"));
            QGuiApplication::clipboard()->clear();
            key(Qt::Key_Y); QTRY_VERIFY(!card->property("visible").toBool());
            QCOMPARE(QGuiApplication::clipboard()->text(), QString("3:3 Or from above"));
        }
        // A note there is that version's too: its marker opens the note, that version read here.
        {
            auto scope = bible->tagScope(); scope["versionId"] = "study";
            QVERIFY2(bible->setScopeNote(scope, "The study's note", QString()), qPrintable(bible->error()));
            const std::function<QQuickItem *(QQuickItem *)> marker = [&](QQuickItem *root) -> QQuickItem * {
                if (root->objectName().startsWith("column:study:blockInlineHit:note:")) return root;
                for (auto child : root->childItems()) if (auto found = marker(child)) return found;
                return nullptr;
            };
            QTRY_VERIFY(marker(window->contentItem()));
            auto mark = marker(window->contentItem());
            QTest::mouseClick(window, Qt::LeftButton, Qt::NoModifier, mark->mapToScene(QPointF(mark->width() / 2, mark->height() / 2)).toPoint());
            QTRY_COMPARE(bible->versionId(), QString("study")); QTRY_VERIFY(prop("notesOpen").toBool());
            // (The two changed places; the Margin, open, leaves a column no room until it closes.)
            QCOMPARE(bible->noteText(), QString("The study's note")); QCOMPARE(prop("columnIds").toStringList(), QStringList{"brief"});
            key(Qt::Key_Escape); QTRY_VERIFY(!prop("notesOpen").toBool()); QTRY_COMPARE(shown(), QStringList{"brief"});
            QVERIFY(bible->deleteNoteScope(scope));
            read("brief"); QCOMPARE(shown(), QStringList{"study"});
            QTRY_VERIFY(object("columnReader:study") && !object("columnReader:study")->property("building").toBool());
        }
        // A window without room folds the columns away, keeping what is
        // wanted; a version opened beside then opens in a window.
        window->resize(820, 800);
        QTRY_VERIFY(shown().isEmpty()); QCOMPARE(prop("columnIds").toStringList(), QStringList{"study"});
        QTRY_VERIFY(!item("columnLabelStrip")->isVisible());
        choose("wide"); key(Qt::Key_Return); QTRY_VERIFY(!card->property("visible").toBool());
        QCOMPARE(beside.count(), 1); QCOMPARE(beside.last().first().toString(), QString("wide"));
        window->resize(1500, 800); QTRY_COMPARE(shown(), QStringList{"study"});
        // shift enter: in a window, whatever room there is.
        choose("wide"); key(Qt::Key_Return, Qt::ShiftModifier); QTRY_VERIFY(!card->property("visible").toBool());
        QCOMPARE(beside.count(), 2); QCOMPARE(shown(), QStringList{"study"});
        // A column's version name opens its menu: Read here, Open in a window, Close.
        {
            // (In the strip that stays at the column's top, wherever the text is.)
            QTRY_VERIFY(item("columnLabelMouse:study"));
            auto name = item("columnLabelMouse:study"); auto menu = object("contextMenu");
            QTest::mouseClick(window, Qt::LeftButton, Qt::NoModifier, name->mapToScene(QPointF(name->width() / 2, name->height() / 2)).toPoint());
            QTRY_VERIFY(menu->property("visible").toBool());
            QStringList ids;
            for (const auto &entry : value(menu->property("layout")).toList()) if (!entry.toMap()["separator"].toBool()) ids << entry.toMap()["id"].toString();
            QCOMPARE(ids, QStringList({"readHere", "columnWindow", "closeColumn"}));
            QVERIFY(QMetaObject::invokeMethod(menu, "triggerId", Q_ARG(QVariant, QString("closeColumn"))));
            QTRY_VERIFY(shown().isEmpty()); QVERIFY(bible->savedColumns().isEmpty());
            // The strip's cross closes its column, too.
            bible->saveColumns({"study"}); QVERIFY(QMetaObject::invokeMethod(window, "setColumns", Q_ARG(QVariant, QStringList{"study"})));
            QTRY_COMPARE(shown(), QStringList{"study"}); QTRY_VERIFY(item("columnClose:study"));
            auto cross = item("columnClose:study");
            QTest::mouseClick(window, Qt::LeftButton, Qt::NoModifier, cross->mapToScene(QPointF(cross->width() / 2, cross->height() / 2)).toPoint());
            QTRY_VERIFY(shown().isEmpty());
        }
        // What was saved is what a window opens with.
        bible->saveColumns({"study", "wide"});
        QCOMPARE(bible->savedColumns(), QStringList({"study", "wide"}));
    }
    // Open beside: shift C (Commands, the version button's menu) opens the one
    // other version beside this window at once, or the Compare card to choose
    // one in; enter opens it there. In Versions, ctrl enter opens the
    // highlighted one beside.
    void openBesideFromVersions() {
        // (Too narrow a window for a column beside the text: a version beside
        // opens in a window of its own. besideColumns has the columns.)
        window->resize(820, 800); QCoreApplication::processEvents();
        // With one version there is nothing to read beside: shift C says so.
        call("readerFocus"); key(Qt::Key_C, Qt::ShiftModifier);
        QVERIFY(!object("besideDialog")); QVERIFY(!object("peekCard")->property("visible").toBool());
        QCOMPARE(object("toast")->property("text").toString(), QString("Add another version to read beside"));
        install(other);
        const QString here = bible->versionAbbreviation(), hereId = bible->versionId();
        const auto otherVersion = [&] {
            for (const auto &row : bible->versions()) if (!row.toMap()["active"].toBool()) return row.toMap();
            return QVariantMap();
        };
        const QString besideId = otherVersion()["id"].toString();
        QSignalSpy beside(window, SIGNAL(besideRequested(QString)));
        // With two, shift C opens the other at once: nothing to choose.
        navigate("John 1:1"); key(Qt::Key_C, Qt::ShiftModifier);
        QCOMPARE(beside.count(), 1); QCOMPARE(beside.last().first().toString(), besideId);
        QVERIFY(!object("peekCard")->property("visible").toBool()); QVERIFY(!object("versionDialog")->property("visible").toBool());
        // Versions (ctrl v): enter switches, ctrl enter opens beside.
        auto dialog = object("versionDialog"); auto list = object("versionResults");
        key(Qt::Key_V, Qt::ControlModifier); QTRY_VERIFY(dialog->property("opened").toBool());
        QCOMPARE(object("versionTitle")->property("text").toString(), QString("Versions"));
        const auto rows = value(list->property("model")).toList();
        for (int i = 0; i < rows.size(); ++i) if (!rows[i].toMap()["active"].toBool()) list->setProperty("currentIndex", i);
        QVERIFY(object("versionHints")->property("plainText").toString().contains("ctrl enter beside"));
        key(Qt::Key_Return, Qt::ControlModifier); QTRY_VERIFY(!dialog->property("visible").toBool());
        QCOMPARE(beside.count(), 2); QCOMPARE(bible->versionAbbreviation(), here);
        // The version button's menu: switch, the other version beside (by
        // name, at once), and stop following while following.
        call("readerFocus");
        auto button = item("versionControl"); auto menu = object("contextMenu");
        const auto rightClick = [&] {
            QTest::mouseClick(window, Qt::RightButton, Qt::NoModifier, button->mapToScene(QPointF(button->width() / 2, button->height() / 2)).toPoint());
            QTRY_VERIFY(menu->property("visible").toBool());
        };
        const auto entries = [&] { return value(menu->property("layout")).toList(); };
        const auto ids = [&] {
            QStringList list;
            for (const auto &entry : entries()) list << entry.toMap()["id"].toString();
            return list;
        };
        rightClick(); QCOMPARE(ids(), QStringList({"switch", "beside"}));
        QCOMPARE(entries()[1].toMap()["text"].toString(), "Open " + otherVersion()["abbreviation"].toString() + " beside");
        QVERIFY(QMetaObject::invokeMethod(menu, "triggerId", Q_ARG(QVariant, QString("beside"))));
        QTRY_COMPARE(beside.count(), 3); QVERIFY(!object("peekCard")->property("visible").toBool());
        // With more, shift C asks which in the Compare card: the versions not
        // read here, with the selection's text in each; enter opens beside.
        install(third); navigate("John 1:1");
        const QString thirdHere = bible->versionId();
        key(Qt::Key_C, Qt::ShiftModifier);
        auto card = object("peekCard");
        const auto choices = [&] { return value(window->property("compareRows")).toList(); };
        QTRY_VERIFY(card->property("opened").toBool()); QVERIFY(!dialog->property("visible").toBool());
        QCOMPARE(object("peekTitle")->property("text").toString(), QString("Open beside · John 1:1"));
        QCOMPARE(object("peekHints")->property("plainText").toString(), QString("enter open beside    shift enter in a window    y copy"));
        QCOMPARE(choices().size(), 2);
        for (const auto &row : choices()) QVERIFY(row.toMap()["versionId"].toString() != thirdHere);
        {
            QStringList texts;
            for (const auto &row : choices()) if (row.toMap()["versionId"].toString() == hereId) texts << row.toMap()["text"].toString();
            QCOMPARE(texts, QStringList{"Another edition."});
        }
        // Arrows choose; enter opens the chosen one beside.
        QCOMPARE(window->property("compareRow").toInt(), 0);
        key(Qt::Key_Down); QCOMPARE(window->property("compareRow").toInt(), 1);
        const QString second = choices()[1].toMap()["versionId"].toString();
        key(Qt::Key_Return); QTRY_VERIFY(!card->property("visible").toBool());
        QCOMPARE(beside.count(), 4); QCOMPARE(beside.last().first().toString(), second);
        // The menu's entry asks too; esc cancels.
        call("readerFocus");
        rightClick(); QCOMPARE(entries()[1].toMap()["text"].toString(), QString("Open beside…"));
        QVERIFY(QMetaObject::invokeMethod(menu, "triggerId", Q_ARG(QVariant, QString("beside"))));
        QTRY_VERIFY(card->property("opened").toBool());
        QCOMPARE(choices().size(), 2);
        key(Qt::Key_Escape); QTRY_VERIFY(!card->property("visible").toBool()); QCOMPARE(beside.count(), 4);
        // A click chooses a row; o opens it beside too, as in Compare.
        key(Qt::Key_C, Qt::ShiftModifier); QTRY_VERIFY(card->property("opened").toBool());
        QTRY_VERIFY(item("peekRow:1"));
        auto row = item("peekRow:1");
        const QString clicked = choices()[1].toMap()["versionId"].toString();
        QTest::mouseClick(window, Qt::LeftButton, Qt::NoModifier, row->mapToScene(QPointF(row->width() / 2, row->height() / 2)).toPoint());
        QTRY_COMPARE(window->property("compareRow").toInt(), 1);
        key(Qt::Key_O); QTRY_VERIFY(!card->property("visible").toBool());
        QCOMPARE(beside.count(), 5); QCOMPARE(beside.last().first().toString(), clicked);
        // Nothing selected: the versions are listed by name alone.
        bible->clearSelection(); call("readerFocus"); key(Qt::Key_C, Qt::ShiftModifier);
        QTRY_VERIFY(card->property("opened").toBool());
        QCOMPARE(object("peekTitle")->property("text").toString(), QString("Open beside"));
        QCOMPARE(object("peekHints")->property("plainText").toString(), QString("enter open beside    shift enter in a window"));
        QCOMPARE(choices().size(), 2); QVERIFY(choices()[0].toMap()["text"].toString().isEmpty());
        key(Qt::Key_Escape); QTRY_VERIFY(!card->property("visible").toBool());
        // And c, with a selection, still lists every version, enter switching to the chosen one.
        navigate("John 1:1"); key(Qt::Key_C); QTRY_VERIFY(card->property("opened").toBool());
        QCOMPARE(choices().size(), 3);
        QCOMPARE(object("peekHints")->property("plainText").toString(), QString("enter switch    y copy    o beside"));
        key(Qt::Key_Escape); QTRY_VERIFY(!card->property("visible").toBool());
        window->setProperty("followPartner", "KJV"); call("readerFocus");
        rightClick(); QCOMPARE(ids(), QStringList({"switch", "beside", "unfollow"}));
        QCOMPARE(entries().last().toMap()["text"].toString(), QString("Stop following KJV"));
        QSignalSpy unfollow(window, SIGNAL(unfollowRequested()));
        QVERIFY(QMetaObject::invokeMethod(menu, "triggerId", Q_ARG(QVariant, QString("unfollow"))));
        QTRY_COMPARE(unfollow.count(), 1);
    }
    void studyOpensWithoutSelection() {
        // A freshly opened chapter has no selection; Study studies its first verse.
        for (int via = 0; via < 2; ++via) {
            navigate("John 3"); QCOMPARE(bible->selectedStart(), 0);
            if (via == 0) openStudy();
            else {
                auto control = object("relatedControl"); QVERIFY(control);
                QVERIFY(control->property("enabled").toBool());
                QVERIFY(QMetaObject::invokeMethod(control, "clicked"));
                QTRY_VERIFY(studyOpen());
            }
            QCOMPARE(bible->selectedStart(), 1); QCOMPARE(bible->selectionReference(), QString("John 3:1"));
            {   // A rule under the header, as in Marks.
                auto header = item("studyHeader"), rule = item("studyHeaderRule");
                QVERIFY(header && rule && rule->isVisible()); QCOMPARE(rule->height(), 1.0);
                const auto t = header->mapToScene(QPointF(0, header->height())), r = rule->mapToScene(QPointF());
                QVERIFY(r.y() >= t.y()); QVERIFY(r.y() - t.y() < 20); QCOMPARE(rule->width(), header->width());
            }
            closeStudy();
        }
    }
    void seeAlsoSectionsAndKeys() {
        navigate("John 1:1");
        openStudy();
        QCOMPARE(object("studyTitle")->property("text").toString(), QString("See also"));
        // One list in sections: the source's own \\x targets in source order,
        // then its parallel passages (Matthew 1:5–6 is also OpenBible's), then
        // OpenBible.info's (for John 1:1 this fixture has none left).
        QStringList references, sections;
        for (const auto &row : rows()) { references << row.toMap()["reference"].toString(); sections << row.toMap()["section"].toString(); }
        QVERIFY(!references.isEmpty());
        for (const auto &section : sections) QCOMPARE(section, QString("openBible"));
        QTRY_VERIFY(item("studySection:openBible") && item("studySection:openBible")->isVisible());
        QVERIFY(QMetaObject::invokeMethod(object("studyList"), "positionViewAtBeginning"));
        QVERIFY(!item("studySearch")->isVisible()); QVERIFY(!item("studyTabs"));
        // Shared list keys and motions, across sections (headings are never stops).
        QTRY_VERIFY(item("studyList")->hasActiveFocus());
        QCOMPARE(studyIndex(), 0);
        key(Qt::Key_J); QCOMPARE(studyIndex(), 1);
        key(Qt::Key_Down); QCOMPARE(studyIndex(), 2);
        key(Qt::Key_K); QCOMPARE(studyIndex(), 1);
        key(Qt::Key_G, Qt::ShiftModifier); QCOMPARE(studyIndex(), references.size() - 1);
        key(Qt::Key_G); key(Qt::Key_G); QCOMPARE(studyIndex(), 0);
        key(Qt::Key_D, Qt::ControlModifier); QCOMPARE(studyIndex(), qMin(5, int(references.size()) - 1));
        key(Qt::Key_U, Qt::ControlModifier); QCOMPARE(studyIndex(), 0);
        // h and l step nothing: there are no tabs.
        key(Qt::Key_L); key(Qt::Key_H); QCOMPARE(studyIndex(), 0); QVERIFY(studyOpen());
        key(Qt::Key_J);
        QApplication::clipboard()->clear();
        key(Qt::Key_Y);
        QTRY_VERIFY(QApplication::clipboard()->text().contains(references[1]));
        // d quotes the row on the Desk.
        QVERIFY(bible->deskPage().isEmpty());
        key(Qt::Key_D); QTRY_VERIFY(bible->deskPage().contains(QStringLiteral("> \u2014 ") + references[1]));
        // Enter opens the row as a History jump and keeps the panel open on its
        // passage (opening from inside never re-roots it while it has focus).
        const int jumps = prop("jumpStack").toList().size();
        key(Qt::Key_Return);
        QTRY_COMPARE(bible->selectionReference(), references[1]);
        QVERIFY(prop("jumpStack").toList().size() > jumps);
        QVERIFY(studyOpen()); QCOMPARE(rows().size(), references.size());
        closeStudy();
        // Nothing for a passage: it says so, and how tagging gathers passages.
        navigate("Genesis 1:2");
        openStudy();
        QVERIFY(rows().isEmpty());
        QCOMPARE(object("studyEmpty")->property("text").toString(), QString("Nothing goes with Genesis 1:2 yet. Tag it (t) to gather the passages you tag alike."));
        closeStudy();
        // No \\x of its own: the passages tagged alike, in every version; then,
        // last, OpenBible.info's, by votes, under their heading.
        navigate("John 1:14"); QVERIFY(!bible->createAndAssignTag(bible->tagScope(), "Word made flesh").isEmpty());
        navigate("John 3:16"); const QString love = bible->createAndAssignTag(bible->tagScope(), "Love");
        QVERIFY(!love.isEmpty()); QVERIFY(!bible->createAndAssignTag(bible->tagScope(), "Word made flesh").isEmpty());
        bible->selectVerses(3, 3); QVERIFY(bible->setTag(bible->tagScope(), love, true));
        navigate("John 3:16");
        openStudy();
        references.clear(); sections.clear();
        for (const auto &row : rows()) { references << row.toMap()["reference"].toString(); sections << row.toMap()["section"].toString(); }
        QCOMPARE(references, QStringList({"John 1:14", "John 3:3", "John 3:15", "John 3:36", "John 1:29", "John 1:14", "John 1:18"}));
        QCOMPARE(sections, QStringList({"tags", "tags", "openBible", "openBible", "openBible", "openBible", "openBible"}));
        QCOMPARE(object("studySectionTitle:openBible")->property("text").toString(), QString("Cross-references"));
        QTRY_VERIFY(object("studyRowTitle:2"));
        QCOMPARE(object("studyRowTitle:2")->property("text").toString(), QString("John 3:15"));
        QCOMPARE(object("studySectionTitle:tags")->property("text").toString(), QString("Tagged alike"));
        QVERIFY(object("studySectionTag:Love") && object("studySectionTag:Word made flesh"));
        // A row's tags, the shared one in the accent.
        const QString rowTags = object("studyRowTags:0")->property("text").toString();
        QVERIFY(rowTags.contains(desktop->property("accent").value<QColor>().name() + "\">#Word made flesh")); QVERIFY(!rowTags.contains("Love"));
        // Mouse: a heading's tag keeps only its passages; / filters by words too.
        QTest::mouseClick(window, Qt::LeftButton, Qt::NoModifier,
            item("studySectionTag:Love")->mapToScene(QPointF(item("studySectionTag:Love")->width() / 2, item("studySectionTag:Love")->height() / 2)).toPoint());
        QTRY_COMPARE(rows().size(), 1);
        QCOMPARE(rows()[0].toMap()["reference"].toString(), QString("John 3:3"));
        QVERIFY(item("studySearch")->isVisible()); QCOMPARE(item("studySearch")->property("text").toString(), QString("#Love"));
        QVERIFY(item("studyList")->hasActiveFocus());
        key(Qt::Key_Slash); QTRY_VERIFY(item("studySearch")->hasActiveFocus());
        key(Qt::Key_A, Qt::ControlModifier); for (const char c : QByteArray("1:2")) QTest::keyClick(window, c);
        QTRY_COMPARE(rows().size(), 1); QCOMPARE(rows()[0].toMap()["reference"].toString(), QString("John 1:29"));
        QTest::keyClick(window, 'x'); QTRY_COMPARE(rows().size(), 0);
        QCOMPARE(object("studyEmpty")->property("text").toString(), QString::fromUtf8("Nothing matches “1:2x”."));
        // esc leaves the filter, keeping it; esc again closes See also, and the next open is unfiltered.
        key(Qt::Key_Escape); QTRY_VERIFY(item("studyList")->hasActiveFocus()); QVERIFY(item("studySearch")->isVisible());
        closeStudy();
        openStudy(); QCOMPARE(rows().size(), 7); QVERIFY(!item("studySearch")->isVisible());
        // t edits the current row's tags over the panel.
        key(Qt::Key_G); key(Qt::Key_G); key(Qt::Key_J); key(Qt::Key_T);
        QTRY_VERIFY(object("tagsUi")->property("pickerVisible").toBool());
        QCOMPARE(value(object("tagsUi")->property("editingScope")).toMap()["start"].toInt(), 3);
        key(Qt::Key_Escape); QTRY_VERIFY(!object("tagsUi")->property("pickerVisible").toBool());
        closeStudy();
        // shift L no longer opens the panel.
        call("readerFocus"); key(Qt::Key_L, Qt::ShiftModifier); QTest::qWait(100); QVERIFY(!studyOpen());
    }
    void footnoteMarkersPeekInEveryLayout() {
        for (const QString mode : {"verse", "paragraph", "block"}) {
            setMode(mode); navigate("John 3:16"); bible->clearSelection();
            QTest::qWait(50);
            const bool verseRows = mode == "verse";
            const QString first = verseRows ? "verseFootnoteMark:16.1" : "blockInlineMarker:footnote:footnote:16.1";
            const QString second = verseRows ? "verseFootnoteMark:16.2" : "blockInlineMarker:footnote:footnote:16.2";
            QTRY_VERIFY2(item(first) && item(second), qPrintable(mode));
            QVERIFY(item(first)->isVisible());
            QVERIFY(item(verseRows ? "verseFootnoteMark:3.1" : "blockInlineMarker:footnote:footnote:3.1"));
            auto body = renderedBody(16);
            const QString text = document(body)->toPlainText();
            // Each marker sits right after its anchor word, before the next.
            const int loved = text.indexOf("loved"), world = text.indexOf("the world");
            QVERIFY(loved > 0 && world > loved);
            const auto marker = item(first)->mapRectToItem(qobject_cast<QQuickItem *>(body), item(first)->boundingRect());
            const QRectF afterLoved = caret(body, loved + 5), beforeThe = caret(body, world);
            if (qAbs(afterLoved.y() - beforeThe.y()) < 1) {
                QVERIFY2(marker.left() >= afterLoved.x() - 1 && marker.right() <= beforeThe.x() + 1,
                         qPrintable(QString("%1: %2..%3 not within %4..%5").arg(mode).arg(marker.left()).arg(marker.right()).arg(afterLoved.x()).arg(beforeThe.x())));
            }
            // Cells never reach copied text, and search offsets still map.
            if (!verseRows) {
                const auto mapping = blockMapping(); QVERIFY(mapping);
                int start = -1, end = -1;
                for (const auto &value : mapping->spans()) {
                    const auto span = value.toMap();
                    if (span.value("number").toInt() == 16) { start = span.value("textStart").toInt(); end = span.value("textEnd").toInt(); }
                }
                QVERIFY(start >= 0);
                const QString copied = mapping->selectionText(start, end);
                QCOMPARE(copied, bible->verses()[15].toMap()["text"].toString());
                const int at = copied.indexOf("world");
                QVERIFY(!mapping->searchRectangles({QVariantMap{{"verse",16},{"start",at},{"length",5}}}).isEmpty());
            } else {
                QString plain;
                QMetaObject::invokeMethod(body, "getText", Q_RETURN_ARG(QString, plain), Q_ARG(int, 0), Q_ARG(int, body->property("length").toInt()));
                QVERIFY(plain.remove(QChar(0xfffc)).remove(QChar(0x2060)).contains("For God so loved the world that he gave his Son."));
            }
            // Clicking a marker peeks at its note, in place, below the mark.
            const QPointF mark = item(second)->mapToScene(QPointF(item(second)->width() / 2, item(second)->height() / 2));
            QTest::mouseClick(window, Qt::LeftButton, Qt::NoModifier, mark.toPoint());
            auto peek = object("peekCard");
            QTRY_VERIFY2(peek->property("opened").toBool(), qPrintable(mode));
            QCOMPARE(object("peekBody")->property("text").toString(), QString("Or only begotten"));
            QCOMPARE(object("peekTitle")->property("text").toString(), QString("Footnote b · John 3:16 · 3 of 3"));
            QVERIFY(peek->property("y").toDouble() > mark.y());
            verifyPeekFits();
            QCOMPARE(bible->selectedStart(), 0); // A peek moves nothing.
            QVERIFY(!studyOpen());
            // ↑ steps to the previous note; y copies it and closes.
            key(Qt::Key_Up); QCOMPARE(object("peekBody")->property("text").toString(), QString("Greek agapao"));
            key(Qt::Key_Y); QTRY_VERIFY(!peek->property("visible").toBool());
            QCOMPARE(QGuiApplication::clipboard()->text(), QString("Greek agapao"));
            // enter opens See also on the note's verse, selecting it.
            QTest::mouseClick(window, Qt::LeftButton, Qt::NoModifier, mark.toPoint());
            QTRY_VERIFY(peek->property("opened").toBool());
            key(Qt::Key_Return);
            QTRY_VERIFY2(studyOpen(), qPrintable(mode));
            QCOMPARE(bible->selectionReference(), QString("John 3:16"));
            QCOMPARE(rows().first().toMap()["reference"].toString(), QString("John 3:15"));
            closeStudy();
            // i peeks at the cursor verse's first note; without one it says so.
            call("readerFocus"); key(Qt::Key_I);
            QTRY_VERIFY(peek->property("opened").toBool());
            QCOMPARE(object("peekBody")->property("text").toString(), QString("Greek agapao"));
            key(Qt::Key_Escape); QTRY_VERIFY(!peek->property("visible").toBool());
            bible->selectVerses(4, 4); call("readerFocus"); key(Qt::Key_I);
            QVERIFY(!peek->property("visible").toBool());
            QCOMPARE(object("toast")->property("text").toString(), QString("No footnotes on John 3:4"));
            // Focus mode hides the markers.
            bible->setFocusMode(true);
            QTRY_VERIFY2(!item(first) || !item(first)->isVisible(), qPrintable(mode));
            bible->setFocusMode(false);
            QTRY_VERIFY(item(first) && item(first)->isVisible());
        }
    }
};
int main(int argc, char **argv) {
    QQuickStyle::setStyle("Basic"); QApplication app(argc, argv);
    StudyUiTest test; return QTest::qExec(&test, argc, argv);
}
#include "tst_studyui.moc"
