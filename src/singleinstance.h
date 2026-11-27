#pragma once

#include <QLocalServer>
#include <QLockFile>
#include <QPointer>
#include <QQueue>
#include <functional>

class QWindow;
class QLocalSocket;

// One process owns the data lock; the socket hands launcher requests to it.
class SingleInstance : public QObject
{
    Q_OBJECT
public:
    struct Request {
        QString reference;
        QString importPath;
        QString activationToken;
        QString startupId;
        bool newWindow = true;
        // `omaword lookup [text]`: the passage palette, where you were
        // reading, with `reference` typed into it.
        bool lookup = false;
        // --translation (or a link's ?translation=): the version to read the
        // passage in, by ID or abbreviation.
        QString translation;
        // The readers a primary handing over had open (Result::restore), for
        // the process taking over to open again where they were.
        QString restore;
        static Request fromArguments(const QStringList &references, const QString &importArgument,
                                     bool importProvided);
    };
    // handover: the primary reached runs a build an install has replaced.
    // It has saved and closed its windows and let go of the lock and the
    // socket (release) before saying so: the launch that asked starts again
    // from the top, as the primary if it is first to the lock, and opens
    // `restore` (WindowManager::handOver) with what it was asked for.
    struct Result {
        bool ok; QString error; bool handover; QString restore;
        Result(bool ok, QString error, bool handover = false, QString restore = {})
            : ok(ok), error(std::move(error)), handover(handover), restore(std::move(restore)) {}
    };
    using Reply = std::function<void(Result)>;
    using Handler = std::function<void(const Request &, Reply)>;
    enum class Role { Primary, Secondary, Error };
    static constexpr int MaxFrame = 16384;
    // The readers' places a handover carries, as JSON: within a frame, its quotes escaped.
    static constexpr int MaxRestore = 6000;
    static constexpr int HandoffTimeout = 3000;

    SingleInstance(const QString &dataDirectory, const QString &storageId,
                   const QString &runtimeDirectory, QObject *parent = nullptr);
    Role start();
    QString errorString() const { return m_error; }
    QString endpoint() const { return m_endpoint; }
    // Install only after QML and the initial CLI action have been initialized.
    // Reply acknowledges acceptance (an import may still be running).
    void setHandler(Handler handler);
    void forward(const Request &request, Reply reply, int timeoutMs = HandoffTimeout);
    // A primary handing over: no longer the primary, before it replies so.
    // Requests still waiting are answered the same, and start again too.
    void release();
    static Result handedOver(const QString &restore = {});
    static void activateWindow(QWindow *window, const Request &request,
                               QObject *context, Reply reply);

private:
    struct Pending { QPointer<QLocalSocket> socket; Request request; };
    void acceptConnections();
    void dispatch();
    void respond(QLocalSocket *socket, Result result);
    QLockFile m_lock;
    QLocalServer m_server;
    QString m_endpoint, m_error;
    QQueue<Pending> m_pending;
    Handler m_handler;
    bool m_dispatching = false, m_released = false;
    int m_connections = 0;
};
