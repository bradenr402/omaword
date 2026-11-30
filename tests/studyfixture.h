#pragma once

#include "studylibrary.h"
#include <QHash>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QTimer>
#include <cstring>

// AO Lab's study files, served from memory: a commentary and the original
// languages' words as its API lays them out (a file for a book list, a file
// a chapter), in small original text.
namespace StudyFixture {
class Reply : public QNetworkReply
{
public:
    Reply(const QNetworkRequest &request, const QByteArray &body, int status, bool hold, QObject *parent)
        : QNetworkReply(parent), m_body(body)
    {
        setRequest(request); setUrl(request.url()); setOperation(QNetworkAccessManager::GetOperation);
        open(QIODevice::ReadOnly);
        if (hold) return;
        QTimer::singleShot(0, this, [this, status] {
            if (isFinished()) return;
            setAttribute(QNetworkRequest::HttpStatusCodeAttribute, status);
            if (status == 404) setError(ContentNotFoundError, "Not found");
            emit metaDataChanged();
            if (isFinished()) return;
            emit readyRead();
            emit downloadProgress(m_body.size(), m_body.size());
            if (isFinished()) return;
            setFinished(true);
            emit finished();
        });
    }
    void abort() override { if (!isFinished()) { setError(OperationCanceledError, "Canceled"); setFinished(true); emit finished(); } }
    qint64 bytesAvailable() const override { return m_body.size() - m_offset + QNetworkReply::bytesAvailable(); }
protected:
    qint64 readData(char *data, qint64 maximum) override
    {
        const qint64 count = std::min<qint64>(maximum, m_body.size() - m_offset);
        if (count <= 0) return isFinished() ? -1 : 0;
        std::memcpy(data, m_body.constData() + m_offset, size_t(count));
        m_offset += count;
        return count;
    }
private:
    QByteArray m_body;
    qint64 m_offset = 0;
};
// Each path's body, or 404; `hold`: replies that never come.
class Network : public QNetworkAccessManager
{
public:
    QHash<QString, QByteArray> bodies;
    QStringList paths;
    bool hold = false;
    int active = 0, mostActive = 0;
protected:
    QNetworkReply *createRequest(Operation, const QNetworkRequest &request, QIODevice *) override
    {
        const QString path = request.url().path();
        paths << path;
        auto *reply = new Reply(request, bodies.value(path), bodies.contains(path) ? 200 : 404, hold, this);
        mostActive = std::max(mostActive, ++active);
        connect(reply, &QNetworkReply::finished, this, [this] { --active; });
        return reply;
    }
};
inline QByteArray json(const QJsonObject &object) { return QJsonDocument(object).toJson(QJsonDocument::Compact); }
inline QJsonObject bookEntry(const QString &code, int chapters, int first, int last, const QString &introduction = {})
{
    return {{"id", code}, {"numberOfChapters", chapters}, {"firstChapterNumber", first}, {"lastChapterNumber", last}, {"introduction", introduction}};
}
// A commentary (an ID of the bundled catalog, in original words): Genesis 1,
// and John 1 and 3 of 1 to 3 (it has nothing on John 2, as AO Lab's have gaps).
inline void commentary(Network &network, const QString &id = QStringLiteral("matthew-henry"))
{
    const QString base = "/api/c/" + id + '/';
    const auto chapter = [&](const QString &code, int number, const QString &introduction, const QList<QPair<int, QStringList>> &entries) {
        QJsonArray content;
        for (const auto &[verse, parts] : entries)
            content.append(QJsonObject{{"type", "verse"}, {"number", verse}, {"content", QJsonArray::fromStringList(parts)}});
        network.bodies.insert(base + code + '/' + QString::number(number) + ".json", json({{"commentary", QJsonObject{{"id", id}}},
            {"book", QJsonObject{{"id", code}}}, {"chapter", QJsonObject{{"number", number}, {"introduction", introduction.isEmpty() ? QJsonValue() : QJsonValue(introduction)},
                                                                         {"content", content}}}}));
    };
    network.bodies.insert(base + "books.json", json({{"commentary", QJsonObject{{"id", id}}},
        {"books", QJsonArray{bookEntry("GEN", 1, 1, 1, "An original introduction to Genesis."), bookEntry("JHN", 2, 1, 3, "An original introduction to John.")}}}));
    chapter("GEN", 1, "The fixture's Genesis 1.", {{1, {"On the beginning, in original words.", "A second paragraph on it."}}, {3, {"On the light, from verse 3."}}});
    chapter("JHN", 1, {}, {{1, {"On the Word, in original words."}}});
    chapter("JHN", 3, "The fixture's John 3: a ruler by night.", {{1, {"On Nicodemus, from verse 1 to 15."}}, {16, {"On the love of God (see Rom 5:8)."}},
                                                                  {22, {"On John's witness, to the chapter's end."}}});
}
// The words: John 3:16's first three, and Genesis 1:1's first two. Two verses
// have every word, so that their glosses are a text word for word: John 3:36
// (the study fixture's text of it, with the marks a gloss can have) and
// Genesis 1:2 ("The day’s light was light.": one English word for two words).
inline void words(Network &network)
{
    const QString base = "/api/d/" + StudyLibrary::wordsId() + '/';
    const auto word = [](int position, int place, const QString &language, const QString &text, const QString &transliteration,
                         const QString &parsing, const QString &full, const QString &strongs, const QString &gloss) {
        return QJsonObject{{"pos", position}, {"bsbPos", place}, {"language", language}, {"text", text}, {"transliteration", transliteration},
                           {"parsing", parsing}, {"parsingFull", full}, {"strongs", strongs}, {"gloss", gloss.isNull() ? QJsonValue() : QJsonValue(gloss)}};
    };
    const auto chapter = [&](const QString &code, int number, const QJsonArray &content) {
        network.bodies.insert(base + code + '/' + QString::number(number) + ".json", json({{"dataset", QJsonObject{{"id", StudyLibrary::wordsId()}}},
            {"book", QJsonObject{{"id", code}}}, {"chapter", QJsonObject{{"number", number}, {"content", content}}}}));
    };
    network.bodies.insert(base + "books.json", json({{"dataset", QJsonObject{{"id", StudyLibrary::wordsId()}}},
        {"books", QJsonArray{bookEntry("GEN", 1, 1, 1), bookEntry("JHN", 1, 3, 3)}}}));
    chapter("GEN", 1, {QJsonObject{{"verse", 1}, {"words", QJsonArray{
        word(1, 1, "hebrew", QStringLiteral("בְּרֵאשִׁ֖ית"), "bə·rê·šîṯ", "Prep-b | N-fs", "Preposition-b | Noun - feminine singular", "H7225", "In the beginning"),
        word(2, 3, "hebrew", QStringLiteral("בָּרָ֣א"), "bā·rā", "V-Qal-Perf-3ms", "Verb - Qal - Perfect - third person masculine singular", "H1254", "created")}}},
        QJsonObject{{"verse", 2}, {"words", QJsonArray{
        word(1, 2, "hebrew", QStringLiteral("הָיָה"), "hā·yāh", "V-Qal-Perf-3ms", "Verb - Qal - Perfect - third person masculine singular", "H1961", "was"),
        word(2, 1, "hebrew", QStringLiteral("הָאוֹר"), "hā·'ō·wr", "Art | N-cs", "Article | Noun - common singular", "H0216", QStringLiteral("The day\u2019s light")),
        word(3, 3, "hebrew", QStringLiteral("אוֹר"), "'ō·wr", "N-cs", "Noun - common singular", "H0216", "light")}}}});
    chapter("JHN", 3, {QJsonObject{{"verse", 16}, {"words", QJsonArray{
        word(1, 4, "greek", QStringLiteral("Οὕτως"), QStringLiteral("Houtōs"), "Adv", "Adverb", "G3779", "so"),
        word(2, 1, "greek", QStringLiteral("γὰρ"), "gar", "Conj", "Conjunction", "G1063", "For"),
        word(3, 5, "greek", QStringLiteral("ἠγάπησεν"), QStringLiteral("ēgapēsen"), "V-AIA-3S", "Verb - Aorist Indicative Active - 3rd Person Singular", "G0025", "loved")}}},
        QJsonObject{{"verse", 35}, {"words", QJsonArray{
        word(1, 2, "greek", QStringLiteral("ἀγαπᾷ"), "agapa", "V-PIA-3S", "Verb - Present Indicative Active - 3rd Person Singular", "G0025", "loves"),
        word(2, 1, "greek", QStringLiteral("ὁ"), "ho", "Art-NMS", "Article - Nominative Masculine Singular", "G3588", QString())}}},
        QJsonObject{{"verse", 36}, {"words", QJsonArray{
        word(1, 2, "greek", QStringLiteral("λόγος"), "logos", "N-NMS", "Noun - Nominative Masculine Singular", "G3056", "study text 3:36"),
        word(2, 4, "greek", QStringLiteral("ἱκανός"), "hikanos", "Adj-NMS", "Adjective - Nominative Masculine Singular", "G2425", "enough ordinary"),
        word(3, 1, "greek", QStringLiteral("ἀρχή"), QStringLiteral("archē"), "N-NFS", "Noun - Nominative Feminine Singular", "G0746", "Original"),
        word(4, 3, "greek", QStringLiteral("σύν"), "syn", "Prep", "Preposition", "G4862", "{with}"),
        word(5, 5, "greek", QStringLiteral("ῥῆμα"), QStringLiteral("rhēma"), "N-ANP", "Noun - Accusative Neuter Plural", "G4487", "[words] to wrap"),
        word(6, 6, "greek", QStringLiteral("δέ"), "de", "Conj", "Conjunction", "G1161", ". . ."),
        word(7, 7, "greek", QStringLiteral("γραμμή"), QStringLiteral("grammē"), "N-AFS", "Noun - Accusative Feminine Singular", "", "across a reading line")}}}});
}
inline StudyLibrary::Dependencies dependencies(Network &network, const QString &directory)
{
    StudyLibrary::Dependencies result;
    result.manager = &network;
    result.dataDirectory = directory;
    result.stallTimeoutMs = 500;
    result.totalTimeoutMs = 3000;
    return result;
}
}
