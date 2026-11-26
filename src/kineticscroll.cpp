#include "kineticscroll.h"
#include "brand.h"

#include <QCoreApplication>
#include <QQmlEngine>
#include <QQuickWindow>
#include <QScreen>
#include <QWheelEvent>
#include <cmath>

static void registerKineticScroll()
{
    static const auto module = (Brand::name() + QStringLiteral(".Reader")).toUtf8();
    qmlRegisterType<KineticScroll>(module.constData(), 1, 0, "KineticScroll");
}
Q_COREAPP_STARTUP_FUNCTION(registerKineticScroll)

namespace {
// Momentum falls to 1/e of its speed in this long (seconds): a flick at v
// px/s travels v times it.
const qreal glide = 0.4;
// A notch covers 1 - 1/e of what is left of it in this long.
const qreal ease = 0.07;
// Momentum: slower than this at the lift there is none, under `slowest` it
// ends, and no flick is faster than `fastest` (px/s).
const qreal least = 100, slowest = 12, fastest = 24000;
// A flick the same way as the momentum it interrupted, at least this fast, adds to it.
const qreal boost = 400;
// The lift's speed is that of the last `window` ms of the scroll; fingers
// still for `still` ms before lifting leave none.
const qint64 window = 100, still = 80;
}

KineticScroll::KineticScroll(QObject *parent) : QObject(parent)
{
    m_clock.start();
}

KineticScroll::~KineticScroll()
{
    if (m_target) m_target->removeEventFilter(this);
    if (m_window) m_window->removeEventFilter(this);
}

void KineticScroll::setTarget(QQuickItem *target)
{
    if (m_target == target) return;
    stop();
    if (m_target) { m_target->removeEventFilter(this); disconnect(m_target, nullptr, this, nullptr); }
    m_target = target;
    if (m_target) {
        m_target->installEventFilter(this);
        connect(m_target, &QQuickItem::windowChanged, this, &KineticScroll::watchWindow);
    }
    watchWindow();
    emit targetChanged();
}

void KineticScroll::componentComplete()
{
    if (!m_target) setTarget(qobject_cast<QQuickItem *>(parent()));
}

// A key or a press anywhere in the window ends momentum, as a hand on the
// page would: what they do places the view themselves.
void KineticScroll::watchWindow()
{
    QObject *window = m_target ? m_target->window() : nullptr;
    if (window == m_window) return;
    if (m_window) m_window->removeEventFilter(this);
    m_window = window;
    if (m_window) m_window->installEventFilter(this);
}

bool KineticScroll::eventFilter(QObject *watched, QEvent *event)
{
    if (watched == m_target && event->type() == QEvent::Wheel) return wheel(static_cast<QWheelEvent *>(event));
    if (watched == m_window && m_ticker.state() == QAbstractAnimation::Running
        && (event->type() == QEvent::KeyPress || event->type() == QEvent::MouseButtonPress || event->type() == QEvent::TouchBegin)) {
        stop();
        rest();
    }
    return false;
}

void KineticScroll::setMoving(bool moving)
{
    if (m_moving == moving) return;
    m_moving = moving;
    emit movingChanged();
}

void KineticScroll::stop()
{
    m_velocity = 0; m_pending = 0; m_carried = 0;
    m_ticker.stop();
    if (!m_touching) setMoving(false);
}

// At rest the text stands on whole device pixels, as sharp wherever a scroll
// ends (a fractional scale puts even whole positions between them).
void KineticScroll::rest()
{
    m_ticker.stop();
    if (m_target) {
        const auto view = m_target->window();
        const qreal ratio = view ? view->effectiveDevicePixelRatio() : 1.0;
        const qreal y = m_target->property("contentY").toReal(), whole = std::round(y * ratio) / ratio;
        if (!qFuzzyCompare(y + 1, whole + 1)) scrollBy(whole - y);
    }
    setMoving(false);
}

void KineticScroll::run()
{
    if (m_ticker.state() == QAbstractAnimation::Running) return;
    m_lastTick = 0;
    m_ticker.start();
}

// How far the view can go that way (`direction` < 0 up): its Flickable's bounds.
qreal KineticScroll::room(qreal direction) const
{
    if (!m_target) return 0;
    const qreal y = m_target->property("contentY").toReal(), origin = m_target->property("originY").toReal();
    const qreal top = origin - m_target->property("topMargin").toReal();
    const qreal end = std::max(top, origin + m_target->property("contentHeight").toReal()
        + m_target->property("bottomMargin").toReal() - m_target->height());
    return direction < 0 ? std::max(0.0, y - top) : std::max(0.0, end - y);
}

// Scrolls by `delta` as far as there is room; how far it went.
qreal KineticScroll::scrollBy(qreal delta)
{
    if (!m_target || delta == 0) return 0;
    const qreal moved = delta < 0 ? -std::min(-delta, room(-1)) : std::min(delta, room(1));
    if (moved != 0) m_target->setProperty("contentY", m_target->property("contentY").toReal() + moved);
    return moved;
}

// How far the fingers moved (px, the wheel's sign). Qt's pixelDelta is whole
// pixels, the part of one carried to the next event, so a slow scroll goes in
// steps; on Wayland angleDelta is the same distance in twelfths, used where
// the two agree.
qreal KineticScroll::fingerDelta(const QWheelEvent *event) const
{
    const qreal pixels = event->pixelDelta().y(), angle = event->angleDelta().y();
    if (angle == 0) return pixels;
    const qreal fine = angle / 12.0;
    return std::abs(fine - pixels) < 1.5 ? fine : pixels;
}

// The fingers' speed as they lift (px/s).
qreal KineticScroll::liftVelocity(qint64 now) const
{
    if (m_samples.size() < 2 || now - m_samples.last().time > still) return 0;
    const qint64 from = m_samples.last().time - window;
    int first = m_samples.size() - 1;
    while (first > 0 && m_samples[first - 1].time >= from) --first;
    const qint64 span = m_samples.last().time - m_samples[first].time;
    if (span <= 0) return 0;
    // (The first sample's distance was covered before its time.)
    qreal distance = 0;
    for (int i = first + 1; i < m_samples.size(); ++i) distance += m_samples[i].delta;
    return distance * 1000.0 / span;
}

bool KineticScroll::wheel(QWheelEvent *event)
{
    if (!m_target->property("interactive").toBool()) return false;
    const qint64 now = event->timestamp() ? qint64(event->timestamp()) : m_clock.elapsed();
    bool accepted = false;
    switch (event->phase()) {
    case Qt::ScrollBegin:
        m_carried = m_velocity; m_carriedAt = now;
        m_velocity = 0; m_pending = 0;
        m_ticker.stop();
        m_samples.clear();
        m_touching = true; m_touchMoved = false;
        break;
    case Qt::ScrollUpdate:
    case Qt::ScrollMomentum: {
        if (!m_touching) { m_touching = true; m_touchMoved = false; m_samples.clear(); m_carried = 0; stop(); }
        const qreal delta = -fingerDelta(event) * m_gain;
        if (delta == 0) { accepted = m_touchMoved; break; }
        if (!m_touchMoved && scrollBy(delta) != 0) { m_touchMoved = true; setMoving(true); emit started(); }
        else if (m_touchMoved) scrollBy(delta);
        m_samples.append({now, delta});
        while (m_samples.size() > 2 && m_samples.first().time < now - 2 * window) m_samples.removeFirst();
        accepted = m_touchMoved;
        break;
    }
    case Qt::ScrollEnd: {
        if (!m_touching) break;
        m_touching = false;
        accepted = m_touchMoved;
        qreal velocity = m_touchMoved ? liftVelocity(now) : 0;
        if (std::abs(velocity) >= boost && velocity * m_carried > 0)
            velocity += m_carried * std::exp(-qreal(now - m_carriedAt) / (1000.0 * glide));
        m_carried = 0;
        if (std::abs(velocity) >= least) {
            m_velocity = std::clamp(velocity, -fastest, fastest);
            run();
        } else if (m_moving) rest();
        break;
    }
    case Qt::NoScrollPhase: {
        // A wheel: notches (angleDelta, 120 each). Pixels alone (a touchpad
        // that tells neither where its scroll begins nor ends) are followed.
        const qreal notches = event->angleDelta().y() / 120.0;
        const qreal delta = notches != 0 ? -notches * m_notch : -event->pixelDelta().y() * m_gain;
        if (delta == 0 || room(delta) < 0.5) break;
        accepted = true;
        m_velocity = 0; m_carried = 0;
        setMoving(true);
        emit started();
        if (notches == 0 || !m_animated) { m_pending = 0; scrollBy(delta); rest(); break; }
        // (Another way: what was left of the last notch is dropped.)
        if (m_pending * delta < 0) m_pending = 0;
        m_pending += delta;
        run();
        break;
    }
    }
    event->setAccepted(accepted);
    return true;
}

void KineticScroll::tick(int time)
{
    qreal elapsed = (time - m_lastTick) / 1000.0;
    m_lastTick = time;
    if (elapsed <= 0 || !m_target) return;
    // Animation time is whole milliseconds, 16 then 17 then 17 at 60 Hz:
    // a frame's own length keeps the steps even.
    if (const auto view = m_target->window(); view && view->screen() && view->screen()->refreshRate() > 0) {
        const qreal frame = 1.0 / view->screen()->refreshRate();
        if (std::abs(elapsed - frame) < 0.0015) elapsed = frame;
    }
    qreal delta = 0;
    if (m_pending != 0) {
        qreal step = m_pending * (1 - std::exp(-elapsed / ease));
        if (std::abs(m_pending - step) < 0.5) step = m_pending;
        m_pending -= step;
        delta += step;
    }
    if (m_velocity != 0) {
        const qreal kept = std::exp(-elapsed / glide);
        delta += m_velocity * glide * (1 - kept);
        m_velocity *= kept;
        if (std::abs(m_velocity) < slowest) m_velocity = 0;
    }
    const qreal moved = scrollBy(delta);
    // The end of the text: of all of it, the scroll's too; of what is made
    // so far, it goes on when more is.
    if (std::abs(moved - delta) > 0.01 && !(delta < 0 ? m_moreBefore : m_moreAfter)) { m_velocity = 0; m_pending = 0; }
    if (m_velocity == 0 && m_pending == 0) rest();
}
