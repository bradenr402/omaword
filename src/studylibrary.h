#pragma once

#include <QFileSystemWatcher>
#include <QHash>
#include <QObject>
#include <QPointer>
#include <QSet>
#include <QTimer>
#include <QUrl>
#include <QVariantList>
#include <functional>
#include <memory>

class QNetworkAccessManager;
class QNetworkReply;

// What a reader studies beside the Bible text, each a file of its own in the
// data directory (study-<id>.sqlite): commentaries from AO Lab, and the
// words of the original languages (the Berean Standard Bible's interlinear
// tables, AO Lab's dataset "bsb-interlinear"), read with the bundled brief
// lexicon (resources/lexicon.bin). Nothing in them is the reader's own: a
// file is installed whole (AO Lab serves a chapter a file, so it is
// downloaded a chapter at a time into a staged file, checked, and renamed
// into place) and removed whole. Every StudyLibrary of a data directory
// notices what another does there, another process's too (a directory watch).
class StudyLibrary : public QObject
{
    Q_OBJECT
    // Everything offered: the original languages' words first, then AO
    // Lab's English commentaries (the bundled resources/commentaries.json),
    // those suggested to begin with before the rest by name. Each {id, kind
    // ("words" or "commentary"), name, shortName, blurb, website, licenseUrl,
    // license, revision (AO Lab's), chapters, installed, current (the
    // installed copy is AO Lab's revision)}.
    Q_PROPERTY(QVariantList catalog READ catalog NOTIFY installedChanged)
    // The commentaries installed, in the catalog's order.
    Q_PROPERTY(QVariantList commentaries READ commentaries NOTIFY installedChanged)
    Q_PROPERTY(bool wordsInstalled READ wordsInstalled NOTIFY installedChanged)
    Q_PROPERTY(bool busy READ busy NOTIFY busyChanged)
    // The one being installed ("" for none), and how far along it is.
    Q_PROPERTY(QString installing READ installing NOTIFY busyChanged)
    Q_PROPERTY(qreal progress READ progress NOTIFY progressChanged)
    Q_PROPERTY(QString error READ error NOTIFY errorChanged)

public:
    // Explicit dependency injection for tests. A supplied manager must outlive
    // this object. Only this constructor can transform AO Lab's URLs.
    struct Dependencies {
        QNetworkAccessManager *manager = nullptr;
        std::function<QUrl(const QUrl &)> urlTransform;
        QString dataDirectory;
        // One response, and everything an installation downloads.
        qint64 maximumResponseBytes = 8 * 1024 * 1024;
        qint64 maximumBytes = 512 * 1024 * 1024;
        int stallTimeoutMs = 30000;
        int totalTimeoutMs = 20 * 60 * 1000;
        int parallel = 8;
    };
    explicit StudyLibrary(QObject *parent = nullptr);
    explicit StudyLibrary(const Dependencies &dependencies, QObject *parent = nullptr);
    ~StudyLibrary() override;

    // The original languages' words: AO Lab's dataset, and their ID here.
    static QString wordsId() { return QStringLiteral("bsb-interlinear"); }
    static bool validId(const QString &id);

    QVariantList catalog() const;
    QVariantList commentaries() const;
    bool wordsInstalled() const { return m_installed.contains(wordsId()); }
    bool busy() const { return m_job != nullptr; }
    QString installing() const;
    qreal progress() const { return m_progress; }
    QString error() const { return m_error; }
    // A catalog entry by its ID or its short name, in any case ({} for none).
    Q_INVOKABLE QVariantMap entry(const QString &name) const;

    // Downloads and installs a catalog entry, or replaces the installed copy
    // (busy until done; error says why it failed). One at a time.
    Q_INVOKABLE void install(const QString &id);
    Q_INVOKABLE void cancel();
    Q_INVOKABLE bool remove(const QString &id);
    Q_INVOKABLE void clearError();

    // A commentary on a chapter: {id, name, shortName, bookIntroduction (in
    // the book's first chapter), introduction, entries [{verse, text}] in
    // order}; an entry runs from its verse to the one before the next. {}
    // where it is not installed; no entries where it has nothing there.
    Q_INVOKABLE QVariantMap commentary(const QString &id, int book, int chapter) const;
    // A verse's words in their own order: {position, place (among the
    // Berean Standard Bible's words), language, text, transliteration,
    // parsing, parsingFull, strongs, gloss (the BSB's words for it), and
    // from the lexicon lemma, lemmaTransliteration, meaning, definition}.
    Q_INVOKABLE QVariantList words(int book, int chapter, int verse) const;
    // Where a verse's words are in the Berean Standard Bible's text of that
    // verse. The glosses, in that Bible's order, are its text word for word,
    // so each word of the text belongs to one of them. For each word that
    // has a gloss, in the order of the text: {position (as words() has it),
    // start, length (its gloss in `text`)}. Empty where `text` is not the
    // glosses word for word (another version, or another revision): nothing
    // is matched by likeness.
    Q_INVOKABLE QVariantList wordPlaces(int book, int chapter, int verse, const QString &text) const;
    // Every verse with a word (by its Strong's number), in Bible order:
    // {book, chapter, verse, count}; at most `limit` of them (0: all).
    Q_INVOKABLE QVariantList wordVerses(const QString &strongs, int limit = 0) const;
    // {strongs, lemma, transliteration, meaning, definition, occurrences,
    // verses}; {} for a number neither the lexicon nor the words have.
    Q_INVOKABLE QVariantMap lexeme(const QString &strongs) const;

signals:
    void installedChanged();
    void busyChanged();
    void progressChanged();
    void errorChanged();
    // An installation ended well.
    void installed(QString id);

private:
    struct Job;
    struct Request { int book = 0; QString code; int chapter = 0; };
    void loadCatalog();
    QString path(const QString &id) const;
    QVariantMap readMetadata(const QString &id) const;
    void scan();
    QString connection(const QString &id) const;
    void closeConnections();
    QUrl url(const QString &kind, const QString &id, const QString &rest) const;
    QNetworkReply *get(const QUrl &url);
    void booksReceived(QNetworkReply *reply);
    void pump();
    void chapterReceived(QNetworkReply *reply, const Request &request);
    bool store(const Request &request, const QByteArray &body, QString *error);
    void finish();
    void fail(const QString &message);
    void endJob();
    void setProgress(qreal value);
    void setError(const QString &message);

    Dependencies m_dependencies;
    QNetworkAccessManager *m_manager;
    QVariantList m_catalog;
    // Installed: each one's metadata, as its file has it.
    QHash<QString, QVariantMap> m_installed;
    QString m_signature;
    QFileSystemWatcher m_watch;
    QTimer m_scanTimer, m_stallTimer, m_totalTimer;
    mutable QSet<QString> m_connections;
    std::unique_ptr<Job> m_job;
    qreal m_progress = 0;
    QString m_error;
};
