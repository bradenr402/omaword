#pragma once

#include <QAbstractAnimation>
#include <QElapsedTimer>
#include <QList>
#include <QObject>
#include <QPointer>
#include <QQmlParserStatus>
#include <QQuickItem>

class QWheelEvent;

// The wheel and the touchpad over a Flickable, in place of its own handling:
// on Wayland a Flickable follows a touchpad pixel for whole pixel and stops
// with the fingers (Qt 6.12: nothing flicks when a scroll ends, and the
// compositor sends no momentum), and a wheel notch is 72 px whatever the
// text's size. Here the text follows the fingers by parts of a pixel, goes
// on when they lift and slows as a web page does, and a notch eases over
// `notch` px.
//
// Everything is added to where the Flickable is (never aimed at a place), so
// what else moves it meanwhile (text arriving above the view, held in place)
// neither stops a scroll nor is undone by it.
class KineticScroll : public QObject, public QQmlParserStatus
{
    Q_OBJECT
    Q_INTERFACES(QQmlParserStatus)
    // The Flickable scrolled (vertically): its wheel events come here
    // instead. In QML, the Flickable it is declared in, unless given another.
    Q_PROPERTY(QQuickItem *target READ target WRITE setTarget NOTIFY targetChanged)
    // How far the text moves for the touchpad's own distance: Omarchy slows
    // the touchpad's scroll to 0.4 for browsers, which multiply it again;
    // taken as it comes, text would move at 0.4 of the fingers.
    Q_PROPERTY(qreal gain MEMBER m_gain NOTIFY settingsChanged)
    // How far a wheel notch scrolls.
    Q_PROPERTY(qreal notch MEMBER m_notch NOTIFY settingsChanged)
    // Whether a notch eases (else it jumps). The touchpad's momentum is the
    // hand's own motion going on, and stays either way.
    Q_PROPERTY(bool animated MEMBER m_animated NOTIFY settingsChanged)
    // More is coming past the top or the end (text still being made): a
    // scroll reaching there waits for it instead of ending.
    Q_PROPERTY(bool moreBefore MEMBER m_moreBefore NOTIFY settingsChanged)
    Q_PROPERTY(bool moreAfter MEMBER m_moreAfter NOTIFY settingsChanged)
    // Fingers scrolling, momentum, or a notch easing.
    Q_PROPERTY(bool moving READ moving NOTIFY movingChanged)
public:
    explicit KineticScroll(QObject *parent = nullptr);
    ~KineticScroll() override;
    QQuickItem *target() const { return m_target; }
    void setTarget(QQuickItem *target);
    void classBegin() override {}
    void componentComplete() override;
    bool moving() const { return m_moving; }
    // The momentum's speed now (px/s, down the text positive); 0 without.
    Q_INVOKABLE qreal velocity() const { return m_velocity; }
    // Ends momentum and easing where they are (something else places the view).
    Q_INVOKABLE void stop();
signals:
    void targetChanged();
    void settingsChanged();
    void movingChanged();
    // The wheel or the fingers began to scroll.
    void started();
protected:
    bool eventFilter(QObject *watched, QEvent *event) override;
private:
    struct Sample { qint64 time; qreal delta; };
    class Ticker : public QAbstractAnimation
    {
    public:
        explicit Ticker(KineticScroll *owner) : QAbstractAnimation(owner), m_owner(owner) {}
        int duration() const override { return -1; }
    protected:
        void updateCurrentTime(int time) override { m_owner->tick(time); }
    private:
        KineticScroll *m_owner;
    };
    bool wheel(QWheelEvent *event);
    void watchWindow();
    void tick(int time);
    void run();
    void rest();
    void setMoving(bool moving);
    qreal room(qreal direction) const;
    qreal scrollBy(qreal delta);
    qreal fingerDelta(const QWheelEvent *event) const;
    qreal liftVelocity(qint64 now) const;

    QPointer<QQuickItem> m_target;
    QPointer<QObject> m_window;
    Ticker m_ticker{this};
    QElapsedTimer m_clock;
    QList<Sample> m_samples;
    qreal m_gain = 2.5, m_notch = 72;
    bool m_animated = true, m_moreBefore = false, m_moreAfter = false;
    bool m_moving = false, m_touching = false, m_touchMoved = false;
    // Momentum (px/s) and what a notch has yet to travel (px).
    qreal m_velocity = 0, m_pending = 0;
    // The momentum a new touch interrupted: a flick the same way adds to it.
    qreal m_carried = 0;
    qint64 m_carriedAt = 0;
    int m_lastTick = 0;
};
