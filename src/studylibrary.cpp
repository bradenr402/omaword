#include "studylibrary.h"
#include "biblebooks.h"
#include "brand.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QRegularExpression>
#include <QSqlDatabase>
#include <QSqlError>
#include <QSqlQuery>
#include <QStandardPaths>
#include <QUuid>
#include <algorithm>
#include <cstdio>

// Q_INIT_RESOURCE cannot be used inside a namespace.
static void initStudyResources() { Q_INIT_RESOURCE(core); }

namespace {
const int schemaVersion = 1;
const QString format = QStringLiteral("omaword-study");

// The bundled brief lexicon (bin/lexicon), decoded once on first use.
struct Lexeme { QString word, transliteration, gloss, definition; };
const QHash<QString, Lexeme> &lexicon()
{
    static const QHash<QString, Lexeme> data = [] {
        QHash<QString, Lexeme> entries;
        initStudyResources();
        QFile file(QStringLiteral(":/resources/lexicon.bin"));
        if (!file.open(QIODevice::ReadOnly)) return entries;
        const QByteArray bytes = qUncompress(file.readAll());
        if (!bytes.startsWith("OWLX\x01")) return entries;
        const QString text = QString::fromUtf8(bytes.mid(5));
        for (const auto line : QStringView(text).split(u'\n')) {
            const auto fields = line.split(u'\t');
            if (fields.size() != 5) continue;
            entries.insert(fields[0].toString(), {fields[1].toString(), fields[2].toString(), fields[3].toString(),
                                                  fields[4].toString().replace(QChar(0x2028), QChar('\n'))});
        }
        return entries;
    }();
    return data;
}

// What the commentaries are called for short, and the ones to begin with,
// in this order, each with a line saying what it is.
struct Known { const char *id, *shortName, *blurb; };
const Known known[] = {
    {"matthew-henry", "Matthew Henry", QT_TRANSLATE_NOOP("StudyLibrary", "A devotional exposition of the whole Bible")},
    {"jamieson-fausset-brown", "JFB", QT_TRANSLATE_NOOP("StudyLibrary", "Concise notes, verse by verse, on the whole Bible")},
    {"tyndale", "Tyndale Notes", QT_TRANSLATE_NOOP("StudyLibrary", "Modern study notes on the whole Bible")},
    {"john-gill", "Gill", QT_TRANSLATE_NOOP("StudyLibrary", "A full exposition, verse by verse, of the whole Bible")},
    {"keil-delitzsch", "Keil & Delitzsch", QT_TRANSLATE_NOOP("StudyLibrary", "The Old Testament, from the Hebrew")},
    {"adam-clarke", "Clarke", ""}, {"barnes", "Barnes", ""}, {"john-calvin", "Calvin", ""},
    {"calvincommentaries", "Calvin (collected)", ""}, {"scofield", "Scofield", ""}, {"tsk", "TSK", ""},
    {"geneva", "Geneva Notes", ""}, {"abbott", "Abbott", ""}, {"burkitt", "Burkitt", ""}, {"catena", "Catena Aurea", ""},
    {"dtn", "Darby Notes", ""}, {"family", "Family Notes", ""}, {"lightfoot", "Lightfoot", ""}, {"luther", "Luther", ""},
    {"pnt", "People's NT", ""}, {"quotingpassages", "Quoting Passages", ""}, {"spurious", "Tischendorf", ""},
    {"tfg", "Fourfold Gospel", ""},
};

QString sqlError(const QSqlQuery &query) { return query.lastError().text(); }
// Text to store: never null, which SQLite would take for NULL.
QString stored(const QString &text) { return text.isNull() ? QStringLiteral("") : text; }
}

struct StudyLibrary::Job {
    QString id, kind, temporary, connection;
    QVariantMap entry;
    QList<Request> queue;
    qsizetype next = 0;
    int done = 0;
    // Each book's chapters as AO Lab counts them, and those received.
    QHash<int, int> expected, got;
    QHash<int, QString> codes;
    qint64 received = 0, rows = 0;
    QSet<QNetworkReply *> replies;
};

bool StudyLibrary::validId(const QString &id)
{
    static const QRegularExpression pattern(QStringLiteral("^[a-z0-9][a-z0-9-]{0,63}$"));
    return pattern.match(id).hasMatch();
}

StudyLibrary::StudyLibrary(QObject *parent) : StudyLibrary(Dependencies{}, parent) {}

StudyLibrary::StudyLibrary(const Dependencies &dependencies, QObject *parent)
    : QObject(parent), m_dependencies(dependencies),
      m_manager(dependencies.manager ? dependencies.manager : new QNetworkAccessManager(this))
{
    if (m_dependencies.dataDirectory.isEmpty())
        m_dependencies.dataDirectory = QStandardPaths::writableLocation(QStandardPaths::AppDataLocation);
    loadCatalog();
    m_stallTimer.setSingleShot(true);
    m_totalTimer.setSingleShot(true);
    connect(&m_stallTimer, &QTimer::timeout, this, [this] { fail(tr("Download stalled. Please retry.")); });
    connect(&m_totalTimer, &QTimer::timeout, this, [this] { fail(tr("Download timed out. Please retry.")); });
    m_scanTimer.setSingleShot(true);
    m_scanTimer.setInterval(250);
    connect(&m_scanTimer, &QTimer::timeout, this, &StudyLibrary::scan);
    connect(&m_watch, &QFileSystemWatcher::directoryChanged, &m_scanTimer, qOverload<>(&QTimer::start));
    if (QDir().mkpath(m_dependencies.dataDirectory)) m_watch.addPath(m_dependencies.dataDirectory);
    scan();
}

StudyLibrary::~StudyLibrary()
{
    if (m_job) endJob();
    closeConnections();
}

void StudyLibrary::loadCatalog()
{
    initStudyResources();
    m_catalog.clear();
    m_catalog.append(QVariantMap{{"id", wordsId()}, {"kind", "words"}, {"name", tr("Original languages")},
        {"shortName", tr("Greek & Hebrew")}, {"suggested", 1},
        {"blurb", tr("The Greek and Hebrew words of each verse, from the Berean Standard Bible's interlinear")},
        {"website", "https://berean.bible/"}, {"licenseUrl", "https://berean.bible/terms.htm"},
        {"license", tr("The Berean Standard Bible and its interlinear tables are in the public domain. The brief lexicon is by "
                       "STEPBible.org, based on work at Tyndale House Cambridge (CC BY 4.0).")},
        {"revision", QString()}, {"chapters", 1189}});
    QFile source(QStringLiteral(":/resources/commentaries.json"));
    if (!source.open(QIODevice::ReadOnly)) return;
    QVariantList rest;
    for (const auto &value : QJsonDocument::fromJson(source.readAll()).object().value(QStringLiteral("commentaries")).toArray()) {
        const auto object = value.toObject();
        const QString id = object.value(QStringLiteral("id")).toString();
        // English ones: the reader's versions are.
        if (!validId(id) || id == wordsId() || object.value(QStringLiteral("language")).toString() != QStringLiteral("eng")) continue;
        QVariantMap entry{{"id", id}, {"kind", "commentary"}, {"name", object.value(QStringLiteral("name")).toString()},
            {"shortName", object.value(QStringLiteral("name")).toString()}, {"blurb", QString()}, {"suggested", 0},
            {"website", object.value(QStringLiteral("website")).toString()},
            {"licenseUrl", object.value(QStringLiteral("licenseUrl")).toString()},
            {"revision", object.value(QStringLiteral("sha256")).toString()},
            {"chapters", object.value(QStringLiteral("totalNumberOfChapters")).toInt()}};
        QStringList notices;
        for (const char *key : {"licenseNotice", "licenseNotes"})
            if (!object.value(QLatin1String(key)).toString().isEmpty()) notices << object.value(QLatin1String(key)).toString();
        entry.insert(QStringLiteral("license"), notices.join(QStringLiteral("\n\n")));
        int rank = 0;
        for (const auto &one : known) {
            ++rank;
            if (id != QLatin1String(one.id)) continue;
            entry.insert(QStringLiteral("shortName"), QString::fromUtf8(one.shortName));
            if (*one.blurb) { entry.insert(QStringLiteral("blurb"), tr(one.blurb)); entry.insert(QStringLiteral("suggested"), rank + 1); }
        }
        rest.append(entry);
    }
    // Those to begin with first, then by the name shown.
    std::stable_sort(rest.begin(), rest.end(), [](const QVariant &a, const QVariant &b) {
        const auto x = a.toMap(), y = b.toMap();
        const int xRank = x.value("suggested").toInt(), yRank = y.value("suggested").toInt();
        if ((xRank > 0) != (yRank > 0)) return xRank > 0;
        if (xRank != yRank) return xRank < yRank;
        return x.value("name").toString().compare(y.value("name").toString(), Qt::CaseInsensitive) < 0;
    });
    m_catalog += rest;
}

QVariantList StudyLibrary::catalog() const
{
    QVariantList entries;
    for (const auto &value : m_catalog) {
        auto entry = value.toMap();
        const auto installed = m_installed.constFind(entry.value("id").toString());
        entry.insert(QStringLiteral("installed"), installed != m_installed.cend());
        const QString revision = entry.value("revision").toString();
        entry.insert(QStringLiteral("current"), installed != m_installed.cend()
                     && (revision.isEmpty() || installed->value("revision").toString() == revision));
        entries.append(entry);
    }
    return entries;
}

QVariantList StudyLibrary::commentaries() const
{
    QVariantList entries;
    for (const auto &value : catalog())
        if (value.toMap().value("installed").toBool() && value.toMap().value("kind").toString() == QStringLiteral("commentary")) entries.append(value);
    // One installed that AO Lab's catalog no longer lists stays readable.
    for (auto it = m_installed.cbegin(); it != m_installed.cend(); ++it) {
        if (it->value("kind").toString() != QStringLiteral("commentary")) continue;
        if (std::any_of(entries.cbegin(), entries.cend(), [&](const QVariant &entry) { return entry.toMap().value("id").toString() == it.key(); })) continue;
        entries.append(QVariantMap{{"id", it.key()}, {"kind", "commentary"}, {"name", it->value("name")}, {"shortName", it->value("short_name")},
                                   {"website", it->value("website")}, {"licenseUrl", it->value("license_url")}, {"license", it->value("license")},
                                   {"installed", true}, {"current", true}});
    }
    return entries;
}

QVariantMap StudyLibrary::entry(const QString &name) const
{
    const QString wanted = name.trimmed();
    for (const auto &value : catalog())
        if (value.toMap().value("id").toString().compare(wanted, Qt::CaseInsensitive) == 0) return value.toMap();
    for (const auto &value : catalog())
        if (value.toMap().value("shortName").toString().compare(wanted, Qt::CaseInsensitive) == 0) return value.toMap();
    return {};
}

QString StudyLibrary::installing() const { return m_job ? m_job->id : QString(); }

QString StudyLibrary::path(const QString &id) const
{
    return QDir(m_dependencies.dataDirectory).filePath(QStringLiteral("study-") + id + QStringLiteral(".sqlite"));
}

QVariantMap StudyLibrary::readMetadata(const QString &id) const
{
    QVariantMap metadata;
    const QString name = QStringLiteral("study-scan:") + QUuid::createUuid().toString(QUuid::WithoutBraces);
    {
        auto db = QSqlDatabase::addDatabase(QStringLiteral("QSQLITE"), name);
        db.setDatabaseName(path(id));
        db.setConnectOptions(QStringLiteral("QSQLITE_OPEN_READONLY;QSQLITE_BUSY_TIMEOUT=5000"));
        if (db.open()) {
            QSqlQuery query(db);
            if (query.exec(QStringLiteral("SELECT key,value FROM metadata")))
                while (query.next()) metadata.insert(query.value(0).toString(), query.value(1));
        }
        db.close();
    }
    QSqlDatabase::removeDatabase(name);
    // A file of another making, another's ID, or a later schema is not installed.
    if (metadata.value("format").toString() != format || metadata.value("schema").toInt() != schemaVersion
            || metadata.value("id").toString() != id) return {};
    return metadata;
}

void StudyLibrary::scan()
{
    QStringList parts;
    QStringList ids;
    const QDir directory(m_dependencies.dataDirectory);
    for (const auto &info : directory.entryInfoList({QStringLiteral("study-*.sqlite")}, QDir::Files, QDir::Name)) {
        const QString id = info.fileName().mid(6, info.fileName().size() - 13);
        if (!validId(id)) continue;
        ids << id;
        parts << id + ':' + QString::number(info.size()) + ':' + QString::number(info.lastModified().toMSecsSinceEpoch());
    }
    const QString signature = parts.join('\n');
    if (signature == m_signature) return;
    m_signature = signature;
    closeConnections();
    m_installed.clear();
    for (const auto &id : std::as_const(ids)) {
        const auto metadata = readMetadata(id);
        if (!metadata.isEmpty()) m_installed.insert(id, metadata);
    }
    emit installedChanged();
}

QString StudyLibrary::connection(const QString &id) const
{
    const QString name = QStringLiteral("study:%1:%2").arg(quintptr(this)).arg(id);
    if (m_connections.contains(name)) return name;
    {
        auto db = QSqlDatabase::addDatabase(QStringLiteral("QSQLITE"), name);
        db.setDatabaseName(path(id));
        db.setConnectOptions(QStringLiteral("QSQLITE_OPEN_READONLY;QSQLITE_BUSY_TIMEOUT=5000"));
        if (db.open()) { m_connections.insert(name); return name; }
    }
    QSqlDatabase::removeDatabase(name);
    return {};
}

void StudyLibrary::closeConnections()
{
    for (const auto &name : std::as_const(m_connections)) {
        QSqlDatabase::database(name, false).close();
        QSqlDatabase::removeDatabase(name);
    }
    m_connections.clear();
}

QVariantMap StudyLibrary::commentary(const QString &id, int book, int chapter) const
{
    const auto installed = m_installed.constFind(id);
    if (installed == m_installed.cend() || installed->value("kind").toString() != QStringLiteral("commentary")) return {};
    const QString name = connection(id);
    if (name.isEmpty()) return {};
    QVariantMap result{{"id", id}, {"name", installed->value("name")}, {"shortName", installed->value("short_name")},
                       {"bookIntroduction", QString()}, {"introduction", QString()}};
    QSqlQuery query(QSqlDatabase::database(name, false));
    query.prepare(QStringLiteral("SELECT introduction FROM chapters WHERE book=? AND chapter=?"));
    query.addBindValue(book); query.addBindValue(chapter);
    if (query.exec() && query.next()) result.insert(QStringLiteral("introduction"), query.value(0));
    // The book's own introduction opens its first chapter.
    query.prepare(QStringLiteral("SELECT b.introduction FROM books b WHERE b.book=? AND ?=(SELECT MIN(chapter) FROM chapters WHERE book=b.book)"));
    query.addBindValue(book); query.addBindValue(chapter);
    if (query.exec() && query.next()) result.insert(QStringLiteral("bookIntroduction"), query.value(0));
    QVariantList entries;
    query.prepare(QStringLiteral("SELECT verse,text FROM entries WHERE book=? AND chapter=? ORDER BY verse"));
    query.addBindValue(book); query.addBindValue(chapter);
    if (query.exec())
        while (query.next()) entries.append(QVariantMap{{"verse", query.value(0).toInt()}, {"text", query.value(1)}});
    result.insert(QStringLiteral("entries"), entries);
    return result;
}

QVariantList StudyLibrary::words(int book, int chapter, int verse) const
{
    if (!wordsInstalled()) return {};
    const QString name = connection(wordsId());
    if (name.isEmpty()) return {};
    QVariantList rows;
    QSqlQuery query(QSqlDatabase::database(name, false));
    query.prepare(QStringLiteral("SELECT position,place,language,text,transliteration,parsing,parsing_full,strongs,gloss "
                                 "FROM words WHERE book=? AND chapter=? AND verse=? ORDER BY position"));
    query.addBindValue(book); query.addBindValue(chapter); query.addBindValue(verse);
    if (!query.exec()) return rows;
    while (query.next()) {
        const QString strongs = query.value(7).toString();
        const auto known = lexicon().constFind(strongs);
        const bool found = known != lexicon().cend();
        rows.append(QVariantMap{{"position", query.value(0).toInt()}, {"place", query.value(1).toInt()}, {"language", query.value(2)},
            {"text", query.value(3)}, {"transliteration", query.value(4)}, {"parsing", query.value(5)}, {"parsingFull", query.value(6)},
            {"strongs", strongs}, {"gloss", query.value(8)}, {"lemma", found ? known->word : QString()},
            {"lemmaTransliteration", found ? known->transliteration : QString()}, {"meaning", found ? known->gloss : QString()},
            {"definition", found ? known->definition : QString()}});
    }
    return rows;
}

// The words of a text, for wordPlaces: runs of letters and digits. Each
// {start, length}. An apostrophe is not part of a word: a closing quotation
// mark is the same character, and a text can have one between two words.
static QList<QPair<int, int>> textWords(QStringView text)
{
    QList<QPair<int, int>> found;
    for (qsizetype at = 0; at < text.size(); ++at) {
        if (!text.at(at).isLetterOrNumber()) continue;
        qsizetype end = at + 1;
        while (end < text.size() && text.at(end).isLetterOrNumber()) ++end;
        found.append({int(at), int(end - at)});
        at = end;
    }
    return found;
}

QVariantList StudyLibrary::wordPlaces(int book, int chapter, int verse, const QString &text) const
{
    if (!wordsInstalled() || text.isEmpty()) return {};
    const QString name = connection(wordsId());
    if (name.isEmpty()) return {};
    QSqlQuery query(QSqlDatabase::database(name, false));
    query.prepare(QStringLiteral("SELECT position,gloss FROM words WHERE book=? AND chapter=? AND verse=? ORDER BY place,position"));
    query.addBindValue(book); query.addBindValue(chapter); query.addBindValue(verse);
    if (!query.exec()) return {};
    // Each word of the glosses in the Berean Standard Bible's order, and the
    // position of the word that it is the gloss of.
    QStringList glossed;
    QList<int> owners;
    while (query.next()) {
        const QString gloss = query.value(1).toString();
        for (const auto &[start, length] : textWords(gloss)) {
            glossed.append(gloss.mid(start, length));
            owners.append(query.value(0).toInt());
        }
    }
    const auto found = textWords(text);
    if (found.isEmpty() || found.size() != glossed.size()) return {};
    for (int i = 0; i < found.size(); ++i)
        if (QStringView(text).mid(found[i].first, found[i].second) != glossed[i]) return {};
    // One place for each word: from the first word of its gloss to the last.
    QVariantList places;
    for (int i = 0; i < found.size();) {
        int last = i;
        while (last + 1 < found.size() && owners[last + 1] == owners[i]) ++last;
        places.append(QVariantMap{{"position", owners[i]}, {"start", found[i].first},
                                  {"length", found[last].first + found[last].second - found[i].first}});
        i = last + 1;
    }
    return places;
}

QVariantList StudyLibrary::wordVerses(const QString &strongs, int limit) const
{
    if (!wordsInstalled() || strongs.isEmpty()) return {};
    const QString name = connection(wordsId());
    if (name.isEmpty()) return {};
    QVariantList rows;
    QSqlQuery query(QSqlDatabase::database(name, false));
    query.prepare(QStringLiteral("SELECT book,chapter,verse,COUNT(*) FROM words WHERE strongs=? GROUP BY book,chapter,verse "
                                 "ORDER BY book,chapter,verse") + (limit > 0 ? QStringLiteral(" LIMIT %1").arg(limit) : QString()));
    query.addBindValue(strongs.toUpper());
    if (!query.exec()) return rows;
    while (query.next())
        rows.append(QVariantMap{{"book", query.value(0).toInt()}, {"chapter", query.value(1).toInt()},
                                {"verse", query.value(2).toInt()}, {"count", query.value(3).toInt()}});
    return rows;
}

QVariantMap StudyLibrary::lexeme(const QString &strongs) const
{
    const QString number = strongs.trimmed().toUpper();
    const auto known = lexicon().constFind(number);
    int occurrences = 0, verses = 0;
    if (wordsInstalled()) {
        const QString name = connection(wordsId());
        QSqlQuery query(QSqlDatabase::database(name, false));
        query.prepare(QStringLiteral("SELECT COUNT(*),COUNT(DISTINCT book*1000000+chapter*1000+verse) FROM words WHERE strongs=?"));
        query.addBindValue(number);
        if (!name.isEmpty() && query.exec() && query.next()) { occurrences = query.value(0).toInt(); verses = query.value(1).toInt(); }
    }
    if (known == lexicon().cend() && !occurrences) return {};
    const bool found = known != lexicon().cend();
    return {{"strongs", number}, {"lemma", found ? known->word : QString()}, {"transliteration", found ? known->transliteration : QString()},
            {"meaning", found ? known->gloss : QString()}, {"definition", found ? known->definition : QString()},
            {"occurrences", occurrences}, {"verses", verses}};
}

QUrl StudyLibrary::url(const QString &kind, const QString &id, const QString &rest) const
{
    QUrl address(QStringLiteral("https://bible.helloao.org/api/") + (kind == QStringLiteral("words") ? QStringLiteral("d/") : QStringLiteral("c/"))
                 + id + '/' + rest);
    if (m_dependencies.urlTransform) address = m_dependencies.urlTransform(address);
    if (!address.isValid() || address.host().isEmpty()
            || (address.scheme() != QStringLiteral("https") && !(m_dependencies.urlTransform && address.scheme() == QStringLiteral("http"))))
        return {};
    return address;
}

QNetworkReply *StudyLibrary::get(const QUrl &address)
{
    if (address.isEmpty()) return nullptr;
    QNetworkRequest request(address);
    request.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::SameOriginRedirectPolicy);
    request.setMaximumRedirectsAllowed(10);
    request.setRawHeader("Accept", "application/json");
    QNetworkReply *reply = m_manager->get(request);
    m_job->replies.insert(reply);
    connect(reply, &QNetworkReply::downloadProgress, this, [this, reply](qint64 received, qint64 total) {
        if (!m_job || !m_job->replies.contains(reply)) return;
        if (received > m_dependencies.maximumResponseBytes || total > m_dependencies.maximumResponseBytes)
            fail(tr("A download exceeds the size limit."));
        else m_stallTimer.start(m_dependencies.stallTimeoutMs);
    });
    return reply;
}

void StudyLibrary::install(const QString &id)
{
    if (m_job) return;
    QVariantMap entry;
    for (const auto &value : m_catalog) if (value.toMap().value("id").toString() == id) entry = value.toMap();
    if (entry.isEmpty()) { setError(tr("AO Lab's catalog has nothing called “%1”.").arg(id)); return; }
    if (m_dependencies.maximumResponseBytes < 64 || m_dependencies.maximumBytes < 64 || m_dependencies.stallTimeoutMs <= 0
            || m_dependencies.totalTimeoutMs <= 0 || m_dependencies.parallel < 1) { setError(tr("Invalid download limits.")); return; }
    setError({});
    setProgress(0);
    m_job = std::make_unique<Job>();
    m_job->id = id;
    m_job->kind = entry.value("kind").toString();
    m_job->entry = entry;
    QNetworkReply *reply = get(url(m_job->kind, id, QStringLiteral("books.json")));
    if (!reply) { m_job.reset(); setError(tr("The download address must use HTTPS.")); return; }
    connect(reply, &QNetworkReply::finished, this, [this, reply] { booksReceived(reply); });
    m_stallTimer.start(m_dependencies.stallTimeoutMs);
    m_totalTimer.start(m_dependencies.totalTimeoutMs);
    emit busyChanged();
}

void StudyLibrary::booksReceived(QNetworkReply *reply)
{
    if (!m_job || !m_job->replies.remove(reply)) return;
    reply->deleteLater();
    const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
    if (status != 200) { fail(reply->error() != QNetworkReply::NoError && !status ? tr("Download failed: %1").arg(reply->errorString())
                                                                                  : tr("Download failed (HTTP %1).").arg(status)); return; }
    const QByteArray body = reply->readAll();
    m_job->received += body.size();
    const auto root = QJsonDocument::fromJson(body).object();
    const bool words = m_job->kind == QStringLiteral("words");
    const auto books = root.value(QStringLiteral("books")).toArray();
    if (root.value(words ? QStringLiteral("dataset") : QStringLiteral("commentary")).toObject().value(QStringLiteral("id")).toString() != m_job->id
            || books.isEmpty() || books.size() > 200) { fail(tr("The response is not what AO Lab's catalog names.")); return; }
    // Staged beside its place, so the rename into it stays on one filesystem.
    m_job->temporary = QDir(m_dependencies.dataDirectory).filePath(QStringLiteral(".study-") + m_job->id + '.'
                       + QUuid::createUuid().toString(QUuid::WithoutBraces) + QStringLiteral(".tmp"));
    m_job->connection = QStringLiteral("study-install:") + QUuid::createUuid().toString(QUuid::WithoutBraces);
    // (Its error, rather than failing inside: failing closes the database, which nothing may still hold.)
    const auto prepare = [&]() -> QString {
    auto db = QSqlDatabase::addDatabase(QStringLiteral("QSQLITE"), m_job->connection);
    db.setDatabaseName(m_job->temporary);
    if (!QDir().mkpath(m_dependencies.dataDirectory) || !db.open()) return tr("Cannot write in the data folder: %1").arg(db.lastError().text());
    QSqlQuery query(db);
    const QStringList tables = words
        ? QStringList{QStringLiteral("CREATE TABLE words(book INTEGER NOT NULL,chapter INTEGER NOT NULL,verse INTEGER NOT NULL,position INTEGER NOT NULL,"
                                     "place INTEGER NOT NULL,language TEXT NOT NULL,text TEXT NOT NULL,transliteration TEXT NOT NULL,parsing TEXT NOT NULL,"
                                     "parsing_full TEXT NOT NULL,strongs TEXT NOT NULL,gloss TEXT NOT NULL,PRIMARY KEY(book,chapter,verse,position)) WITHOUT ROWID")}
        : QStringList{QStringLiteral("CREATE TABLE books(book INTEGER PRIMARY KEY,introduction TEXT NOT NULL)"),
                      QStringLiteral("CREATE TABLE chapters(book INTEGER NOT NULL,chapter INTEGER NOT NULL,introduction TEXT NOT NULL,PRIMARY KEY(book,chapter)) WITHOUT ROWID"),
                      QStringLiteral("CREATE TABLE entries(book INTEGER NOT NULL,chapter INTEGER NOT NULL,verse INTEGER NOT NULL,text TEXT NOT NULL,"
                                     "PRIMARY KEY(book,chapter,verse)) WITHOUT ROWID")};
    for (const auto &statement : QStringList{QStringLiteral("PRAGMA journal_mode=OFF"), QStringLiteral("PRAGMA synchronous=OFF"),
                                             QStringLiteral("CREATE TABLE metadata(key TEXT PRIMARY KEY,value TEXT NOT NULL) WITHOUT ROWID")} + tables)
        if (!query.exec(statement)) return tr("Cannot prepare the download: %1").arg(sqlError(query));
    if (!db.transaction()) return tr("Cannot prepare the download: %1").arg(db.lastError().text());
    for (const auto &value : books) {
        const auto object = value.toObject();
        const QString code = object.value(QStringLiteral("id")).toString();
        const int book = BibleBooks::codeId(code);
        const int first = object.value(QStringLiteral("firstChapterNumber")).toInt(-1), last = object.value(QStringLiteral("lastChapterNumber")).toInt(-1);
        const int count = object.value(QStringLiteral("numberOfChapters")).toInt();
        if (!book) return tr("It has a book %1 does not know: %2.").arg(Brand::name(), code.left(16));
        if (m_job->expected.contains(book) || first < 0 || last < first || last > 999 || count < 1 || count > last - first + 1)
            return tr("AO Lab's list of its books is not valid (%1).").arg(code);
        m_job->expected.insert(book, count);
        m_job->codes.insert(book, code);
        for (int chapter = first; chapter <= last; ++chapter) m_job->queue.append({book, code, chapter});
        if (!words) {
            query.prepare(QStringLiteral("INSERT INTO books(book,introduction) VALUES(?,?)"));
            query.addBindValue(book); query.addBindValue(stored(object.value(QStringLiteral("introduction")).toString().trimmed()));
            if (!query.exec()) return tr("Cannot save the download: %1").arg(sqlError(query));
        }
    }
    return m_job->queue.size() > 4000 ? tr("AO Lab's list of its books is not valid.") : QString();
    };
    const QString error = prepare();
    if (!error.isEmpty()) { fail(error); return; }
    pump();
}

void StudyLibrary::pump()
{
    while (m_job && m_job->replies.size() < m_dependencies.parallel && m_job->next < m_job->queue.size()) {
        const Request request = m_job->queue[m_job->next++];
        QNetworkReply *reply = get(url(m_job->kind, m_job->id, request.code + '/' + QString::number(request.chapter) + QStringLiteral(".json")));
        if (!reply) { fail(tr("The download address must use HTTPS.")); return; }
        connect(reply, &QNetworkReply::finished, this, [this, reply, request] { chapterReceived(reply, request); });
    }
}

void StudyLibrary::chapterReceived(QNetworkReply *reply, const Request &request)
{
    if (!m_job || !m_job->replies.remove(reply)) return;
    reply->deleteLater();
    const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
    // AO Lab numbers a book's chapters from first to last, and has no file
    // for one it has nothing on: the count is checked at the end.
    if (status != 404) {
        if (status != 200) { fail(reply->error() != QNetworkReply::NoError && !status ? tr("Download failed: %1").arg(reply->errorString())
                                                                                      : tr("Download failed (HTTP %1).").arg(status)); return; }
        const QByteArray body = reply->readAll();
        m_job->received += body.size();
        if (m_job->received > m_dependencies.maximumBytes) { fail(tr("The download exceeds the size limit.")); return; }
        QString error;
        if (!store(request, body, &error)) { fail(error); return; }
        ++m_job->got[request.book];
    }
    ++m_job->done;
    m_stallTimer.start(m_dependencies.stallTimeoutMs);
    setProgress(std::min(qreal(0.99), qreal(m_job->done) / qreal(m_job->queue.size())));
    if (m_job->done == m_job->queue.size()) finish();
    else pump();
}

bool StudyLibrary::store(const Request &request, const QByteArray &body, QString *error)
{
    const auto root = QJsonDocument::fromJson(body).object();
    const auto chapter = root.value(QStringLiteral("chapter")).toObject();
    const QString where = request.code + ' ' + QString::number(request.chapter);
    if (root.value(QStringLiteral("book")).toObject().value(QStringLiteral("id")).toString() != request.code
            || chapter.value(QStringLiteral("number")).toInt(-1) != request.chapter || !chapter.value(QStringLiteral("content")).isArray()) {
        *error = tr("AO Lab's %1 is not that chapter.").arg(where); return false;
    }
    QSqlQuery query(QSqlDatabase::database(m_job->connection, false));
    const auto failed = [&] { *error = tr("Cannot save the download: %1").arg(sqlError(query)); return false; };
    if (m_job->kind == QStringLiteral("words")) {
        query.prepare(QStringLiteral("INSERT OR REPLACE INTO words(book,chapter,verse,position,place,language,text,transliteration,parsing,parsing_full,strongs,gloss) "
                                     "VALUES(?,?,?,?,?,?,?,?,?,?,?,?)"));
        for (const auto &value : chapter.value(QStringLiteral("content")).toArray()) {
            const auto verse = value.toObject();
            const int number = verse.value(QStringLiteral("verse")).toInt(-1);
            if (number < 0 || number > 999) continue;
            for (const auto &item : verse.value(QStringLiteral("words")).toArray()) {
                const auto word = item.toObject();
                const int position = word.value(QStringLiteral("pos")).toInt(-1);
                const QString text = word.value(QStringLiteral("text")).toString();
                if (position < 0 || text.isEmpty() || text.size() > 256) continue;
                query.addBindValue(request.book); query.addBindValue(request.chapter); query.addBindValue(number); query.addBindValue(position);
                query.addBindValue(word.value(QStringLiteral("bsbPos")).toInt());
                for (const char *key : {"language", "text", "transliteration", "parsing", "parsingFull", "strongs", "gloss"})
                    query.addBindValue(stored(word.value(QLatin1String(key)).toString().left(1024)));
                if (!query.exec()) return failed();
                ++m_job->rows;
            }
        }
        return true;
    }
    query.prepare(QStringLiteral("INSERT OR REPLACE INTO chapters(book,chapter,introduction) VALUES(?,?,?)"));
    query.addBindValue(request.book); query.addBindValue(request.chapter);
    query.addBindValue(stored(chapter.value(QStringLiteral("introduction")).toString().trimmed()));
    if (!query.exec()) return failed();
    ++m_job->rows;
    // An entry's parts are its paragraphs; two entries on one verse are one.
    QMap<int, QStringList> entries;
    for (const auto &value : chapter.value(QStringLiteral("content")).toArray()) {
        const auto entry = value.toObject();
        const int number = entry.value(QStringLiteral("number")).toInt(-1);
        if (entry.value(QStringLiteral("type")).toString() != QStringLiteral("verse") || number < 0 || number > 999) continue;
        for (const auto &part : entry.value(QStringLiteral("content")).toArray()) {
            const QString text = (part.isString() ? part.toString() : part.toObject().value(QStringLiteral("text")).toString()).trimmed();
            if (!text.isEmpty()) entries[number] << text;
        }
    }
    query.prepare(QStringLiteral("INSERT OR REPLACE INTO entries(book,chapter,verse,text) VALUES(?,?,?,?)"));
    for (auto it = entries.cbegin(); it != entries.cend(); ++it) {
        query.addBindValue(request.book); query.addBindValue(request.chapter); query.addBindValue(it.key());
        query.addBindValue(it.value().join(QStringLiteral("\n\n")));
        if (!query.exec()) return failed();
    }
    return true;
}

void StudyLibrary::finish()
{
    for (auto it = m_job->expected.cbegin(); it != m_job->expected.cend(); ++it) {
        if (m_job->got.value(it.key()) == it.value()) continue;
        fail(tr("AO Lab's copy is incomplete (%1: %2 of %3 chapters). Please retry later.")
             .arg(m_job->codes.value(it.key())).arg(m_job->got.value(it.key())).arg(it.value()));
        return;
    }
    if (!m_job->rows) { fail(tr("AO Lab's copy is empty.")); return; }
    const QString id = m_job->id, temporary = m_job->temporary;
    const auto seal = [&]() -> QString {
        auto db = QSqlDatabase::database(m_job->connection, false);
        QSqlQuery query(db);
        const QVariantMap metadata{{"format", format}, {"schema", schemaVersion}, {"id", id}, {"kind", m_job->kind},
            {"name", m_job->entry.value("name")}, {"short_name", m_job->entry.value("shortName")}, {"website", m_job->entry.value("website")},
            {"license_url", m_job->entry.value("licenseUrl")}, {"license", m_job->entry.value("license")},
            {"revision", m_job->entry.value("revision")}, {"source", QStringLiteral("AO Lab")}};
        for (auto it = metadata.cbegin(); it != metadata.cend(); ++it) {
            query.prepare(QStringLiteral("INSERT INTO metadata(key,value) VALUES(?,?)"));
            query.addBindValue(it.key()); query.addBindValue(stored(it.value().toString()));
            if (!query.exec()) return tr("Cannot save the download: %1").arg(sqlError(query));
        }
        if (!db.commit()) return tr("Cannot save the download: %1").arg(db.lastError().text());
        if (m_job->kind == QStringLiteral("words") && !query.exec(QStringLiteral("CREATE INDEX words_strongs ON words(strongs,book,chapter,verse)")))
            return tr("Cannot save the download: %1").arg(sqlError(query));
        query.finish();
        db.close();
        return {};
    };
    const QString error = seal();
    if (!error.isEmpty()) { fail(error); return; }
    QSqlDatabase::removeDatabase(m_job->connection);
    m_job->connection.clear();
    // Over the copy installed, if any: whoever reads that one keeps it until it looks again.
    closeConnections();
    if (std::rename(QFile::encodeName(temporary).constData(), QFile::encodeName(path(id)).constData()) != 0) {
        fail(tr("Cannot put the download in its place."));
        return;
    }
    m_job->temporary.clear();
    endJob();
    setProgress(1);
    scan();
    emit installed(id);
}

void StudyLibrary::fail(const QString &message)
{
    if (!m_job) return;
    endJob();
    setProgress(0);
    setError(message);
}

void StudyLibrary::endJob()
{
    m_stallTimer.stop();
    m_totalTimer.stop();
    const auto job = std::move(m_job);
    for (QNetworkReply *reply : std::as_const(job->replies)) {
        disconnect(reply, nullptr, this, nullptr);
        if (!reply->isFinished()) reply->abort();
        reply->deleteLater();
    }
    if (!job->connection.isEmpty()) {
        QSqlDatabase::database(job->connection, false).close();
        QSqlDatabase::removeDatabase(job->connection);
    }
    if (!job->temporary.isEmpty()) QFile::remove(job->temporary);
    emit busyChanged();
}

void StudyLibrary::cancel() { if (m_job) fail({}); }

bool StudyLibrary::remove(const QString &id)
{
    if (!validId(id) || !QFileInfo::exists(path(id))) { setError(tr("“%1” is not installed.").arg(id)); return false; }
    if (m_job && m_job->id == id) cancel();
    closeConnections();
    if (!QFile::remove(path(id))) { setError(tr("Cannot remove %1.").arg(id)); return false; }
    setError({});
    scan();
    return true;
}

void StudyLibrary::clearError() { setError({}); }

void StudyLibrary::setProgress(qreal value)
{
    if (m_progress == value) return;
    m_progress = value;
    emit progressChanged();
}

void StudyLibrary::setError(const QString &message)
{
    if (m_error == message) return;
    m_error = message;
    emit errorChanged();
}
