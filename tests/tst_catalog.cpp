#include "testenvironment.h"
#include <QtTest>

#include "versioncatalog.h"
#include "aofixture.h"
#include "studyfixture.h"

#include <QDir>
#include <QFile>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QSignalSpy>
#include <QTcpServer>
#include <QTcpSocket>
#include <QTemporaryDir>
#include <QtEndian>
#include <cstring>

namespace {
QByteArray fixture()
{
    return QJsonDocument(AoFixture::complete("eng_net", {AoFixture::book("GEN", 1,
        {AoFixture::chapter(1, {AoFixture::verse(1, {"Original fixture verse."})})})})).toJson(QJsonDocument::Compact);
}

struct Script {
    QByteArray body = fixture();
    int status = 200;
    qint64 length = -1;
    QNetworkReply::NetworkError error = QNetworkReply::NoError;
    int chunkSize = 64;
    int intervalMs = 0;
    bool hold = false;
};

class FakeReply : public QNetworkReply
{
public:
    FakeReply(const QNetworkRequest &request, Script script, QObject *parent)
        : QNetworkReply(parent), m_script(std::move(script))
    {
        setRequest(request);
        setUrl(request.url());
        setOperation(QNetworkAccessManager::GetOperation);
        open(QIODevice::ReadOnly);
        QTimer::singleShot(0, this, [this] {
            if (isFinished()) return;
            setAttribute(QNetworkRequest::HttpStatusCodeAttribute, m_script.status);
            if (m_script.length >= 0) setHeader(QNetworkRequest::ContentLengthHeader, m_script.length);
            emit metaDataChanged();
            if (!isFinished() && !m_script.hold) step();
        });
    }

    void abort() override
    {
        if (isFinished()) return;
        aborted = true;
        setError(OperationCanceledError, "Canceled");
        setFinished(true);
        emit errorOccurred(OperationCanceledError);
        emit finished();
    }
    qint64 bytesAvailable() const override { return m_buffer.size() + QNetworkReply::bytesAvailable(); }
    bool aborted = false;

protected:
    qint64 readData(char *data, qint64 maximum) override
    {
        const qint64 count = qMin(maximum, qint64(m_buffer.size()));
        if (!count) return isFinished() ? -1 : 0;
        std::memcpy(data, m_buffer.constData(), size_t(count));
        m_buffer.remove(0, count);
        return count;
    }

private:
    void step()
    {
        if (isFinished()) return;
        if (m_offset < m_script.body.size()) {
            const QByteArray chunk = m_script.body.mid(m_offset, m_script.chunkSize);
            m_offset += chunk.size();
            m_buffer += chunk;
            emit readyRead();
            if (isFinished()) return;
            emit downloadProgress(m_offset, m_script.length);
            QTimer::singleShot(m_script.intervalMs, this, [this] { step(); });
            return;
        }
        if (m_script.error != NoError) {
            setError(m_script.error, "Scripted connection failure");
            emit errorOccurred(m_script.error);
        }
        setFinished(true);
        emit finished();
    }
    Script m_script;
    QByteArray m_buffer;
    qsizetype m_offset = 0;
};

class FakeManager : public QNetworkAccessManager
{
public:
    Script script;
    QNetworkRequest lastRequest;
    QPointer<FakeReply> lastReply;
    int requests = 0;
protected:
    QNetworkReply *createRequest(Operation, const QNetworkRequest &request, QIODevice *) override
    {
        ++requests;
        lastRequest = request;
        lastReply = new FakeReply(request, script, this);
        return lastReply;
    }
};

VersionCatalog::Dependencies dependencies(FakeManager &manager, const QTemporaryDir &directory)
{
    VersionCatalog::Dependencies result;
    result.manager = &manager;
    result.cacheDirectory = directory.path();
    result.dataDirectory = directory.path();
    result.stallTimeoutMs = 500;
    result.totalTimeoutMs = 1500;
    return result;
}

QString destination(const QTemporaryDir &directory)
{
    return directory.filePath("catalog/eng_net_complete.json");
}

QByteArray readFile(const QString &path)
{
    QFile file(path);
    return file.open(QIODevice::ReadOnly) ? file.readAll() : QByteArray();
}

bool seedCache(const QTemporaryDir &directory)
{
    if (!QDir(directory.path()).mkpath("catalog")) return false;
    QFile file(destination(directory));
    return file.open(QIODevice::WriteOnly) && file.write("previous cache") == 14;
}
}

class CatalogTest : public QObject
{
    Q_OBJECT
private slots:
    void malformedTranslationDoesNotReplaceCache()
    {
        QTemporaryDir directory; QVERIFY(seedCache(directory));
        FakeManager manager;
        auto root = QJsonDocument::fromJson(fixture()).object();
        auto books = root["books"].toArray(); auto book = books[0].toObject(); book["id"] = "XYZ"; books[0] = book; root["books"] = books;
        manager.script.body = QJsonDocument(root).toJson(QJsonDocument::Compact);
        VersionCatalog catalog(dependencies(manager, directory)); QSignalSpy finished(&catalog, &VersionCatalog::downloadFinished);
        catalog.download("eng_net"); QTRY_VERIFY(!catalog.busy());
        QVERIFY(catalog.error().contains("Unsupported AO book")); QCOMPARE(finished.size(), 0);
        QCOMPARE(readFile(destination(directory)), QByteArray("previous cache"));
    }
    void persistedRefreshAndFailure()
    {
        QTemporaryDir directory;
        FakeManager manager;
        auto config = dependencies(manager, directory);
        auto translation = AoFixture::complete("Case_ID", {}).value("translation").toObject();
        translation["completeTranslationApiLink"] = "/api/Case_ID/complete.json";
        manager.script.body = QJsonDocument(QJsonObject{{"translations", QJsonArray{translation}}}).toJson(QJsonDocument::Compact);
        VersionCatalog catalog(config);
        QCOMPARE(manager.requests, 0);
        QSignalSpy changed(&catalog, &VersionCatalog::entriesChanged);
        catalog.refresh();
        QTRY_COMPARE(changed.size(), 1);
        QCOMPARE(catalog.entries().size(), 1);
        QCOMPARE(catalog.entries().first().toMap()["id"].toString(), "Case_ID");
        QVERIFY(!readFile(directory.filePath("ao-catalog.json")).isEmpty());
        VersionCatalog restarted(config);
        QCOMPARE(restarted.entries(), catalog.entries());
        const auto previous = readFile(directory.filePath("ao-catalog.json"));
        manager.script.body = "{\"error\":\"no catalog\"}";
        catalog.refresh(); QTRY_VERIFY(!catalog.busy()); QVERIFY(!catalog.error().isEmpty());
        QCOMPARE(catalog.entries(), restarted.entries());
        QCOMPARE(readFile(directory.filePath("ao-catalog.json")), previous);
        translation["completeTranslationApiLink"] = "https://foreign.example/complete.json";
        manager.script.body = QJsonDocument(QJsonObject{{"translations", QJsonArray{translation}}}).toJson();
        catalog.refresh(); QTRY_VERIFY(!catalog.busy()); QVERIFY(!catalog.error().isEmpty());
        QCOMPARE(readFile(directory.filePath("ao-catalog.json")), previous);
        QFile corrupt(directory.filePath("ao-catalog.json")); QVERIFY(corrupt.open(QIODevice::WriteOnly)); corrupt.write("broken"); corrupt.close();
        VersionCatalog fallback(config);
        QVERIFY(fallback.entries().size() > 1000); QVERIFY(fallback.error().contains("Saved AO"));
        QCOMPARE(readFile(directory.filePath("ao-catalog.json")), QByteArray("broken"));
    }
    void metadataAndAllowlist()
    {
        QObject parent;
        VersionCatalog bundled(&parent);
        QCOMPARE(bundled.parent(), &parent);
        QVERIFY2(bundled.error().isEmpty(), qPrintable(bundled.error()));
        QVERIFY(bundled.entries().size() > 1000);
        QSet<QString> ids;
        for (const auto &value : bundled.entries()) ids.insert(value.toMap().value("id").toString());
        for (const auto &id : {"eng_net", "BSB", "eng_kjv", "eng_kja", "eng_asv", "eng_ylt", "eng_ojb"}) QVERIFY(ids.contains(id));
        // By the name shown, as a reader looks for one, whatever order AO's IDs give.
        QStringList names;
        for (const auto &value : bundled.entries()) names << value.toMap().value("name").toString();
        for (int i = 1; i < names.size(); ++i)
            QVERIFY2(names[i - 1].compare(names[i], Qt::CaseInsensitive) <= 0, qPrintable(names[i - 1] + " before " + names[i]));
        // Five versions to begin with, in order, each saying what it is.
        QMap<int, QString> suggested;
        for (const auto &value : bundled.entries()) {
            const auto entry = value.toMap();
            if (!entry.value("suggested").toInt()) continue;
            suggested.insert(entry.value("suggested").toInt(), entry.value("id").toString());
            QVERIFY(!entry.value("blurb").toString().isEmpty());
            QVERIFY(entry.value("compatibilityReason").toString().isEmpty());
        }
        QCOMPARE(suggested.values(), QStringList({"eng_net", "eng_kjv", "eng_asv", "BSB", "eng_web"}));

        QTemporaryDir directory;
        FakeManager manager;
        VersionCatalog catalog(dependencies(manager, directory));
        for (const QString &id : {QString("../engnet"), QString("https://example.com/a.zip"), QString("unknown"), QString()}) {
            catalog.download(id);
            QVERIFY(!catalog.error().isEmpty());
            QVERIFY(!catalog.busy());
            catalog.clearError();
            QVERIFY(catalog.error().isEmpty());
        }
        QCOMPARE(manager.requests, 0);
    }

    void streamingAtomicSuccess()
    {
        QTemporaryDir directory;
        QVERIFY(seedCache(directory));
        FakeManager manager;
        manager.script.length = manager.script.body.size();
        VersionCatalog catalog(dependencies(manager, directory));
        QSignalSpy finished(&catalog, &VersionCatalog::downloadFinished);
        QSignalSpy progress(&catalog, &VersionCatalog::progressChanged);
        QSignalSpy busy(&catalog, &VersionCatalog::busyChanged);
        bool partialProgress = false;
        connect(&catalog, &VersionCatalog::progressChanged, this, [&] {
            if (catalog.progress() > 0 && catalog.progress() < 1) {
                partialProgress = true;
                QCOMPARE(readFile(destination(directory)), QByteArray("previous cache"));
            }
        });
        catalog.download("eng_net");
        QVERIFY(catalog.busy());
        catalog.download("BSB");
        QCOMPARE(manager.requests, 1);
        QCOMPARE(manager.lastRequest.url(), QUrl("https://bible.helloao.org/api/eng_net/complete.json"));
        QCOMPARE(manager.lastRequest.attribute(QNetworkRequest::RedirectPolicyAttribute).toInt(),
                 int(QNetworkRequest::SameOriginRedirectPolicy));
        QTRY_COMPARE_WITH_TIMEOUT(finished.size(), 1, 1000);
        QVERIFY(partialProgress);
        QVERIFY(progress.size() > 1);
        QCOMPARE(busy.size(), 2);
        QCOMPARE(catalog.progress(), 1.0);
        QVERIFY(!catalog.busy());
        QVERIFY(catalog.error().isEmpty());
        QCOMPARE(finished[0][0].toUrl(), QUrl::fromLocalFile(destination(directory)));
        QCOMPARE(readFile(destination(directory)), fixture());
        QCOMPARE(QDir(directory.filePath("catalog")).entryList(QDir::Files | QDir::Hidden).size(), 1);
    }

    void failedTransfers_data()
    {
        QTest::addColumn<int>("scenario");
        QTest::addColumn<QString>("message");
        QTest::newRow("404") << 0 << "HTTP 404";
        QTest::newRow("network") << 1 << "connection failure";
        QTest::newRow("html") << 2 << "requested AO";
        QTest::newRow("empty") << 3 << "requested AO";
        QTest::newRow("truncated-json") << 4 << "requested AO";
        QTest::newRow("error-json") << 5 << "requested AO";
        QTest::newRow("oversize-header") << 6 << "size limit";
        QTest::newRow("oversize-stream") << 7 << "size limit";
        QTest::newRow("length-mismatch") << 8 << "incomplete";
        QTest::newRow("partial-response") << 9 << "HTTP 206";
        QTest::newRow("https-downgrade") << 10 << "connection failure";
    }

    void failedTransfers()
    {
        QFETCH(int, scenario);
        QFETCH(QString, message);
        QTemporaryDir directory;
        QVERIFY(seedCache(directory));
        FakeManager manager;
        auto config = dependencies(manager, directory);
        config.maximumBytes = 1024;
        switch (scenario) {
        case 0: manager.script.status = 404; break;
        case 1: manager.script.error = QNetworkReply::RemoteHostClosedError; break;
        case 2: manager.script.body = "<html>Download unavailable</html>"; break;
        case 3: manager.script.body.clear(); break;
        case 4: manager.script.body.chop(22); break;
        case 5: manager.script.body = "{\"error\":\"unavailable\"}"; break;
        case 6: manager.script.length = 1025; break;
        case 7: manager.script.body += QByteArray(1025, 'x'); manager.script.chunkSize = 200; break;
        case 8: manager.script.length = manager.script.body.size() + 1; break;
        case 9: manager.script.status = 206; break;
        case 10: manager.script.error = QNetworkReply::InsecureRedirectError; break;
        }
        VersionCatalog catalog(config);
        QSignalSpy finished(&catalog, &VersionCatalog::downloadFinished);
        catalog.download("eng_net");
        QTRY_VERIFY_WITH_TIMEOUT(!catalog.busy(), 1000);
        QVERIFY2(catalog.error().contains(message), qPrintable(catalog.error()));
        QCOMPARE(finished.size(), 0);
        QCOMPARE(readFile(destination(directory)), QByteArray("previous cache"));
        QCOMPARE(catalog.progress(), 0.0);
        QCOMPARE(QDir(directory.filePath("catalog")).entryList(QDir::Files | QDir::Hidden).size(), 1);
        manager.script = Script{};
        catalog.download("eng_net");
        QVERIFY(catalog.error().isEmpty());
        QTRY_COMPARE_WITH_TIMEOUT(finished.size(), 1, 1000);
        QCOMPARE(readFile(destination(directory)), fixture());
    }

    void cancelAndReuse()
    {
        QTemporaryDir directory;
        QVERIFY(seedCache(directory));
        FakeManager manager;
        manager.script.intervalMs = 20;
        manager.script.length = manager.script.body.size();
        VersionCatalog catalog(dependencies(manager, directory));
        QSignalSpy finished(&catalog, &VersionCatalog::downloadFinished);
        catalog.download("eng_net");
        QTRY_VERIFY_WITH_TIMEOUT(catalog.progress() > 0, 300);
        QPointer<FakeReply> canceled = manager.lastReply;
        catalog.cancel();
        QVERIFY(canceled && canceled->aborted);
        QVERIFY(!catalog.busy());
        QVERIFY(catalog.error().isEmpty());
        QCOMPARE(catalog.progress(), 0.0);
        QCOMPARE(readFile(destination(directory)), QByteArray("previous cache"));
        QCOMPARE(finished.size(), 0);
        catalog.cancel();
        manager.script = Script{};
        catalog.download("eng_net");
        QTRY_COMPARE_WITH_TIMEOUT(finished.size(), 1, 1000);
        QCOMPARE(readFile(destination(directory)), fixture());
    }

    void timeouts_data()
    {
        QTest::addColumn<bool>("stall");
        QTest::newRow("stall") << true;
        QTest::newRow("total-despite-progress") << false;
    }

    void timeouts()
    {
        QFETCH(bool, stall);
        QTemporaryDir directory;
        QVERIFY(seedCache(directory));
        FakeManager manager;
        manager.script.hold = stall;
        manager.script.chunkSize = 1;
        manager.script.intervalMs = 5;
        auto config = dependencies(manager, directory);
        config.stallTimeoutMs = stall ? 40 : 250;
        config.totalTimeoutMs = stall ? 500 : 80;
        VersionCatalog catalog(config);
        QSignalSpy finished(&catalog, &VersionCatalog::downloadFinished);
        catalog.download("eng_net");
        QTRY_VERIFY_WITH_TIMEOUT(!catalog.busy(), 500);
        QVERIFY2(catalog.error().contains(stall ? "stalled" : "timed out"), qPrintable(catalog.error()));
        QCOMPARE(finished.size(), 0);
        QCOMPARE(readFile(destination(directory)), QByteArray("previous cache"));
        manager.script = Script{};
        catalog.download("eng_net");
        QVERIFY(catalog.error().isEmpty());
        QTRY_COMPARE_WITH_TIMEOUT(finished.size(), 1, 500);
    }

    void cacheFailuresAndDestruction()
    {
        QTemporaryDir directory;
        FakeManager manager;
        auto config = dependencies(manager, directory);
        QFile obstruction(directory.filePath("catalog"));
        QVERIFY(obstruction.open(QIODevice::WriteOnly));
        obstruction.close();
        VersionCatalog catalog(config);
        catalog.download("eng_net");
        QVERIFY(!catalog.busy());
        QVERIFY(catalog.error().contains("cache"));
        QCOMPARE(manager.requests, 0);
        QVERIFY(obstruction.remove());
        QVERIFY(seedCache(directory));
        manager.script.hold = true;
        {
            VersionCatalog active(config);
            active.download("eng_net");
            QVERIFY(active.busy());
        }
        QVERIFY(manager.lastReply && manager.lastReply->aborted);
        QCOMPARE(readFile(destination(directory)), QByteArray("previous cache"));
        QCOMPARE(QDir(directory.filePath("catalog")).entryList(QDir::Files | QDir::Hidden).size(), 1);
    }

    void commitFailureAndRetry()
    {
        QTemporaryDir directory;
        FakeManager manager;
        VersionCatalog catalog(dependencies(manager, directory));
        QSignalSpy finished(&catalog, &VersionCatalog::downloadFinished);
        catalog.download("eng_net");
        // Force atomic rename to fail after the staging file was opened.
        QVERIFY(QDir().mkdir(destination(directory)));
        QTRY_VERIFY_WITH_TIMEOUT(!catalog.busy(), 500);
        QVERIFY(catalog.error().contains("Cannot save"));
        QCOMPARE(finished.size(), 0);
        QVERIFY(QDir().rmdir(destination(directory)));
        catalog.download("eng_net");
        QTRY_COMPARE_WITH_TIMEOUT(finished.size(), 1, 500);
        QCOMPARE(readFile(destination(directory)), fixture());
    }

    void cancelFromProgressAndRetry()
    {
        QTemporaryDir directory;
        FakeManager manager;
        manager.script.length = manager.script.body.size();
        VersionCatalog catalog(dependencies(manager, directory));
        QSignalSpy finished(&catalog, &VersionCatalog::downloadFinished);
        bool canceled = false;
        connect(&catalog, &VersionCatalog::progressChanged, this, [&] {
            if (!canceled && catalog.progress() > 0) {
                canceled = true;
                catalog.cancel();
                catalog.download("eng_net");
            }
        });
        catalog.download("eng_net");
        QTRY_COMPARE_WITH_TIMEOUT(finished.size(), 1, 500);
        QCOMPARE(manager.requests, 2);
        QCOMPARE(readFile(destination(directory)), fixture());
        QVERIFY(catalog.error().isEmpty());
    }

    void localServerTransfer()
    {
        QTemporaryDir directory;
        QTcpServer server;
        QVERIFY(server.listen(QHostAddress::LocalHost));
        const QByteArray archive = fixture();
        int requests = 0;
        connect(&server, &QTcpServer::newConnection, this, [&] {
            while (auto *socket = server.nextPendingConnection()) {
                connect(socket, &QTcpSocket::disconnected, socket, &QObject::deleteLater);
                connect(socket, &QTcpSocket::readyRead, socket, [&, socket] {
                    QByteArray request = socket->property("request").toByteArray() + socket->readAll();
                    socket->setProperty("request", request);
                    if (!request.contains("\r\n\r\n") || socket->property("sent").toBool()) return;
                    socket->setProperty("sent", true);
                    ++requests;
                    if (request.startsWith("GET /start ")) {
                        socket->write("HTTP/1.1 302 Found\r\nLocation: /archive\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
                        socket->disconnectFromHost();
                        return;
                    }
                    socket->write("HTTP/1.1 200 OK\r\nContent-Type: application/zip\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n");
                    const auto first = archive.left(31);
                    socket->write(QByteArray::number(first.size(), 16) + "\r\n" + first + "\r\n");
                    QTimer::singleShot(10, socket, [socket, archive] {
                        const auto rest = archive.mid(31);
                        socket->write(QByteArray::number(rest.size(), 16) + "\r\n" + rest + "\r\n0\r\n\r\n");
                        socket->disconnectFromHost();
                    });
                });
            }
        });
        VersionCatalog::Dependencies config;
        config.cacheDirectory = directory.path();
        config.urlTransform = [&](const QUrl &source) {
            if (source.scheme() != "https" || source.host() != "bible.helloao.org") return QUrl();
            return QUrl(QString("http://127.0.0.1:%1/start").arg(server.serverPort()));
        };
        VersionCatalog catalog(config);
        QSignalSpy finished(&catalog, &VersionCatalog::downloadFinished);
        catalog.download("eng_net");
        QTRY_VERIFY_WITH_TIMEOUT(!catalog.busy(), 1000);
        QVERIFY2(catalog.error().isEmpty(), qPrintable(catalog.error()));
        QCOMPARE(requests, 2);
        QCOMPARE(finished.size(), 1);
        QCOMPARE(readFile(finished[0][0].toUrl().toLocalFile()), archive);
    }
    // The study library: what AO Lab's catalog offers, a commentary
    // downloaded a chapter at a time and read by chapter, replaced, and removed.
    void studyCommentaryInstallsAndReads()
    {
        QTemporaryDir directory; StudyFixture::Network network; StudyFixture::commentary(network);
        StudyLibrary library(StudyFixture::dependencies(network, directory.path()));
        // The words first, then the commentaries to begin with, then the rest by name; English ones only.
        const auto catalog = library.catalog();
        QVERIFY(catalog.size() > 15);
        QCOMPARE(catalog[0].toMap()["id"].toString(), StudyLibrary::wordsId()); QCOMPARE(catalog[0].toMap()["kind"].toString(), QString("words"));
        QCOMPARE(catalog[1].toMap()["id"].toString(), QString("matthew-henry")); QCOMPARE(catalog[1].toMap()["shortName"].toString(), QString("Matthew Henry"));
        QVERIFY(!catalog[1].toMap()["blurb"].toString().isEmpty()); QVERIFY(!catalog[1].toMap()["installed"].toBool());
        for (const auto &entry : catalog) { QVERIFY(entry.toMap()["id"].toString() != "dutkant"); QVERIFY(StudyLibrary::validId(entry.toMap()["id"].toString())); }
        QCOMPARE(library.entry("MATTHEW HENRY")["id"].toString(), QString("matthew-henry")); QCOMPARE(library.entry("jfb")["id"].toString(), QString("jamieson-fausset-brown"));
        QVERIFY(library.entry("nothing").isEmpty());
        QVERIFY(library.commentaries().isEmpty()); QVERIFY(library.commentary("matthew-henry", 43, 3).isEmpty());
        // Something not in the catalog is not asked for.
        library.install("not-listed"); QVERIFY(!library.busy()); QVERIFY(library.error().contains("not-listed")); QVERIFY(network.paths.isEmpty());
        QSignalSpy installed(&library, &StudyLibrary::installed), changed(&library, &StudyLibrary::installedChanged);
        library.install("matthew-henry"); QVERIFY(library.busy()); QCOMPARE(library.installing(), QString("matthew-henry")); QVERIFY(library.error().isEmpty());
        QTRY_VERIFY(!library.busy());
        QVERIFY2(library.error().isEmpty(), qPrintable(library.error())); QCOMPARE(installed.size(), 1); QCOMPARE(changed.size(), 1);
        QCOMPARE(library.progress(), 1.0); QVERIFY(library.installing().isEmpty());
        // Its books, then each book's chapters from first to last: John 2, which it lacks, asked for too.
        QCOMPARE(network.paths.first(), QString("/api/c/matthew-henry/books.json")); QCOMPARE(network.paths.size(), 5);
        QVERIFY(network.paths.contains("/api/c/matthew-henry/JHN/2.json"));
        QVERIFY(QFileInfo::exists(directory.filePath("study-matthew-henry.sqlite")));
        QCOMPARE(QDir(directory.path()).entryList(QDir::Files | QDir::Hidden).size(), 1); // Nothing staged is left.
        QCOMPARE(library.commentaries().size(), 1); QVERIFY(library.entry("matthew-henry")["installed"].toBool()); QVERIFY(library.entry("matthew-henry")["current"].toBool());
        // A chapter: its introduction, the book's in its first chapter, and its entries in order, their paragraphs kept.
        auto john = library.commentary("matthew-henry", 43, 3);
        QCOMPARE(john["shortName"].toString(), QString("Matthew Henry")); QCOMPARE(john["introduction"].toString(), QString("The fixture's John 3: a ruler by night."));
        QVERIFY(john["bookIntroduction"].toString().isEmpty());
        const auto entries = john["entries"].toList();
        QCOMPARE(entries.size(), 3); QCOMPARE(entries[1].toMap()["verse"].toInt(), 16); QCOMPARE(entries[1].toMap()["text"].toString(), QString("On the love of God (see Rom 5:8)."));
        QCOMPARE(library.commentary("matthew-henry", 43, 1)["bookIntroduction"].toString(), QString("An original introduction to John."));
        QCOMPARE(library.commentary("matthew-henry", 1, 1)["entries"].toList()[0].toMap()["text"].toString(), QString("On the beginning, in original words.\n\nA second paragraph on it."));
        // Where it has nothing: no entries, and nothing for a commentary not installed.
        QVERIFY(library.commentary("matthew-henry", 43, 2)["entries"].toList().isEmpty()); QVERIFY(library.commentary("john-gill", 43, 3).isEmpty());
        // Another library of the directory notices: one made later, and one that was there.
        StudyLibrary peer(StudyFixture::dependencies(network, directory.path()));
        QCOMPARE(peer.commentaries().size(), 1); QCOMPARE(peer.commentary("matthew-henry", 43, 3)["entries"].toList().size(), 3);
        QSignalSpy peerChanged(&peer, &StudyLibrary::installedChanged);
        // Installed again, AO Lab's copy changed: replaced whole.
        StudyFixture::commentary(network);
        network.bodies["/api/c/matthew-henry/JHN/1.json"].replace("On the Word, in original words.", "On the Word, revised.");
        library.install("matthew-henry"); QTRY_VERIFY(!library.busy()); QVERIFY2(library.error().isEmpty(), qPrintable(library.error()));
        QCOMPARE(library.commentary("matthew-henry", 43, 1)["entries"].toList()[0].toMap()["text"].toString(), QString("On the Word, revised."));
        QTRY_VERIFY(peerChanged.size() > 0);
        QCOMPARE(peer.commentary("matthew-henry", 43, 1)["entries"].toList()[0].toMap()["text"].toString(), QString("On the Word, revised."));
        // Removed: gone for both.
        peerChanged.clear();
        QVERIFY(library.remove("matthew-henry")); QVERIFY(library.commentaries().isEmpty()); QVERIFY(!QFileInfo::exists(directory.filePath("study-matthew-henry.sqlite")));
        QVERIFY(!library.remove("matthew-henry")); QVERIFY(library.error().contains("not installed"));
        QTRY_VERIFY(peerChanged.size() > 0); QVERIFY(peer.commentaries().isEmpty()); QVERIFY(peer.commentary("matthew-henry", 43, 3).isEmpty());
    }
    void studyFailuresLeaveNothing()
    {
        QTemporaryDir directory; StudyFixture::Network network; StudyFixture::commentary(network);
        const auto files = [&] { return QDir(directory.path()).entryList(QDir::Files | QDir::Hidden); };
        const auto attempt = [&](StudyLibrary &library) { library.install("matthew-henry"); QTRY_VERIFY(!library.busy()); QVERIFY(library.commentaries().isEmpty()); QVERIFY2(files().isEmpty(), qPrintable(files().join(' '))); };
        // A chapter AO Lab counts but does not serve: incomplete, and said so.
        {
            const auto kept = network.bodies.take("/api/c/matthew-henry/JHN/3.json");
            StudyLibrary library(StudyFixture::dependencies(network, directory.path())); attempt(library);
            QVERIFY2(library.error().contains("incomplete (JHN: 1 of 2 chapters)"), qPrintable(library.error())); QCOMPARE(library.progress(), 0.0);
            network.bodies.insert("/api/c/matthew-henry/JHN/3.json", kept);
        }
        // Another chapter's file, another commentary's list, a book unknown, a list that is none.
        {
            auto &body = network.bodies["/api/c/matthew-henry/GEN/1.json"]; const auto kept = body;
            QVERIFY(body.contains("\"number\":1},\"commentary\"")); body.replace("\"number\":1},\"commentary\"", "\"number\":2},\"commentary\"");
            StudyLibrary library(StudyFixture::dependencies(network, directory.path())); attempt(library);
            QVERIFY2(library.error().contains("GEN 1 is not that chapter"), qPrintable(library.error()));
            body = kept;
        }
        {
            auto &body = network.bodies["/api/c/matthew-henry/books.json"]; const auto kept = body;
            StudyLibrary library(StudyFixture::dependencies(network, directory.path()));
            body = QByteArray(kept).replace("\"id\":\"matthew-henry\"", "\"id\":\"john-gill\""); attempt(library); QVERIFY(library.error().contains("not what AO Lab's catalog names"));
            body = QByteArray(kept).replace("\"id\":\"GEN\"", "\"id\":\"XYZ\""); attempt(library); QVERIFY2(library.error().contains("does not know: XYZ"), qPrintable(library.error()));
            body = QByteArray(kept).replace("\"lastChapterNumber\":3", "\"lastChapterNumber\":0"); attempt(library); QVERIFY2(library.error().contains("not valid (JHN)"), qPrintable(library.error()));
            body = "<html>not found</html>"; attempt(library); QVERIFY(library.error().contains("not what AO Lab's catalog names"));
            network.bodies.remove("/api/c/matthew-henry/books.json"); attempt(library); QVERIFY2(library.error().contains("HTTP 404"), qPrintable(library.error()));
            network.bodies.insert("/api/c/matthew-henry/books.json", kept);
        }
        // Limits: a response too large, everything too large, a download that stalls.
        {
            auto small = StudyFixture::dependencies(network, directory.path()); small.maximumResponseBytes = 100;
            StudyLibrary library(small); attempt(library); QVERIFY2(library.error().contains("exceeds the size limit"), qPrintable(library.error()));
            auto total = StudyFixture::dependencies(network, directory.path()); total.maximumBytes = 600;
            StudyLibrary whole(total); attempt(whole); QVERIFY2(whole.error().contains("exceeds the size limit"), qPrintable(whole.error()));
            network.hold = true;
            StudyLibrary stalled(StudyFixture::dependencies(network, directory.path())); stalled.install("matthew-henry");
            QTRY_VERIFY_WITH_TIMEOUT(!stalled.busy(), 3000); QVERIFY(stalled.error().contains("stalled")); QVERIFY(files().isEmpty());
            // Cancelled: no error, nothing left; and it installs after.
            stalled.install("matthew-henry"); QVERIFY(stalled.busy()); stalled.cancel(); QVERIFY(!stalled.busy()); QVERIFY(stalled.error().isEmpty()); QVERIFY(files().isEmpty());
            network.hold = false;
            stalled.install("matthew-henry"); QTRY_VERIFY(!stalled.busy()); QVERIFY2(stalled.error().isEmpty(), qPrintable(stalled.error()));
            QCOMPARE(stalled.commentaries().size(), 1);
            // One at a time, and never more requests at once than allowed.
            QVERIFY(network.mostActive <= 8);
        }
        // An address that is not HTTPS is refused before anything is asked.
        {
            auto plain = StudyFixture::dependencies(network, directory.path());
            plain.urlTransform = [](const QUrl &) { return QUrl("ftp://example.invalid/books.json"); };
            const int asked = network.paths.size();
            StudyLibrary library(plain); library.install("john-gill"); QVERIFY(!library.busy()); QVERIFY(library.error().contains("HTTPS")); QCOMPARE(network.paths.size(), asked);
        }
        // A file of another making is not an installed commentary.
        { QFile other(directory.filePath("study-john-gill.sqlite")); QVERIFY(other.open(QIODevice::WriteOnly)); other.write("not a database"); }
        StudyLibrary library(StudyFixture::dependencies(network, directory.path()));
        QCOMPARE(library.commentaries().size(), 1); QVERIFY(!library.entry("john-gill")["installed"].toBool());
    }
    // The original languages' words: each verse's, in their own order, with
    // the bundled lexicon's word for each; and the verses a word is in.
    void studyWordsAndLexicon()
    {
        QTemporaryDir directory; StudyFixture::Network network; StudyFixture::words(network);
        StudyLibrary library(StudyFixture::dependencies(network, directory.path()));
        QVERIFY(!library.wordsInstalled()); QVERIFY(library.words(43, 3, 16).isEmpty()); QVERIFY(library.wordVerses("G0025").isEmpty());
        QVERIFY(library.wordPlaces(43, 3, 16, "For so loved.").isEmpty());
        // The lexicon is bundled: there without the words.
        auto love = library.lexeme("g0025");
        QCOMPARE(love["strongs"].toString(), QString("G0025")); QCOMPARE(love["lemma"].toString(), QStringLiteral("ἀγαπάω")); QCOMPARE(love["meaning"].toString(), QString("to love"));
        QVERIFY(love["definition"].toString().contains("to love")); QVERIFY(!love["definition"].toString().contains('<')); QCOMPARE(love["occurrences"].toInt(), 0);
        auto beginning = library.lexeme("H7225");
        QCOMPARE(beginning["lemma"].toString(), QStringLiteral("רֵאשִׁית")); QVERIFY(!beginning["meaning"].toString().isEmpty()); QVERIFY(beginning["definition"].toString().isEmpty());
        QVERIFY(library.lexeme("G99999").isEmpty());
        library.install(StudyLibrary::wordsId()); QTRY_VERIFY(!library.busy()); QVERIFY2(library.error().isEmpty(), qPrintable(library.error()));
        QVERIFY(library.wordsInstalled()); QVERIFY(library.commentaries().isEmpty()); QVERIFY(library.entry(StudyLibrary::wordsId())["installed"].toBool());
        QCOMPARE(network.paths.first(), QString("/api/d/bsb-interlinear/books.json"));
        const auto words = library.words(43, 3, 16);
        QCOMPARE(words.size(), 3);
        const auto third = words[2].toMap();
        QCOMPARE(third["text"].toString(), QStringLiteral("ἠγάπησεν")); QCOMPARE(third["position"].toInt(), 3); QCOMPARE(third["place"].toInt(), 5);
        QCOMPARE(third["gloss"].toString(), QString("loved")); QCOMPARE(third["strongs"].toString(), QString("G0025")); QCOMPARE(third["language"].toString(), QString("greek"));
        QCOMPARE(third["parsingFull"].toString(), QString("Verb - Aorist Indicative Active - 3rd Person Singular"));
        QCOMPARE(third["lemma"].toString(), QStringLiteral("ἀγαπάω")); QCOMPARE(third["meaning"].toString(), QString("to love"));
        QCOMPARE(library.words(1, 1, 1)[0].toMap()["text"].toString(), QStringLiteral("בְּרֵאשִׁ֖ית")); QVERIFY(library.words(43, 3, 17).isEmpty());
        // A word without a gloss of its own has none.
        QCOMPARE(library.words(43, 3, 35)[1].toMap()["gloss"].toString(), QString());
        // Where the words are in the text that their glosses are word for word: each word has
        // one place, its gloss. Punctuation, and the marks in a gloss, are not words.
        {
            const auto places = [&](int book, int chapter, int verse, const QString &text) {
                QStringList found;
                for (const auto &place : library.wordPlaces(book, chapter, verse, text))
                    found << QString("%1@%2+%3").arg(place.toMap()["position"].toInt()).arg(place.toMap()["start"].toInt()).arg(place.toMap()["length"].toInt());
                return found.join(' ');
            };
            QCOMPARE(places(43, 3, 16, "For so loved."), QString("2@0+3 1@4+2 3@7+5"));
            QCOMPARE(places(43, 3, 36, QStringLiteral("Original study text 3:36 with enough ordinary words to wrap across a reading line.")),
                     QString("3@0+8 1@9+15 4@25+4 2@30+15 5@46+13 7@60+21"));
            // One English word for two words: each is the gloss of its own word, by its place.
            QCOMPARE(places(1, 1, 2, QStringLiteral("\u201cThe day\u2019s light was light.\u201d")), QString("2@1+15 1@17+3 3@21+5"));
            // A closing quotation mark is the same character as an apostrophe: it does not join two words.
            QCOMPARE(places(1, 1, 2, QStringLiteral("The day\u2019s light\u2019was light")), QString("2@0+15 1@16+3 3@20+5"));
            QCOMPARE(places(43, 3, 35, "loves"), QString("1@0+5"));
            // A text that is not the glosses word for word has no places: more words, fewer
            // words, different words, or a different case. A verse without words has none.
            for (const QString other : {"For God so loved the world.", "For so", "For so liked", "for so loved", "", "..."})
                QVERIFY2(library.wordPlaces(43, 3, 16, other).isEmpty(), qPrintable(other));
            QVERIFY(library.wordPlaces(1, 1, 2, QStringLiteral("The days light was light")).isEmpty());
            QVERIFY(library.wordPlaces(43, 3, 17, "For so loved").isEmpty());
        }
        // The verses with a word, in Bible order; counted in the lexicon's entry.
        const auto verses = library.wordVerses("G0025");
        QCOMPARE(verses.size(), 2); QCOMPARE(verses[0].toMap()["verse"].toInt(), 16); QCOMPARE(verses[1].toMap()["verse"].toInt(), 35); QCOMPARE(verses[0].toMap()["book"].toInt(), 43);
        QCOMPARE(library.wordVerses("G0025", 1).size(), 1); QVERIFY(library.wordVerses("H9999").isEmpty());
        love = library.lexeme("G0025"); QCOMPARE(love["occurrences"].toInt(), 2); QCOMPARE(love["verses"].toInt(), 2);
        QVERIFY(library.remove(StudyLibrary::wordsId())); QVERIFY(!library.wordsInstalled()); QVERIFY(library.words(43, 3, 16).isEmpty());
    }
};

QTEST_GUILESS_MAIN(CatalogTest)
#include "tst_catalog.moc"
