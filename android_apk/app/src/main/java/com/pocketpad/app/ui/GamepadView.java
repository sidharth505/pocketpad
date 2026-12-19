package com.pocketpad.app.ui;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.LinearGradient;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.PointF;
import android.graphics.RadialGradient;
import android.graphics.RectF;
import android.graphics.Shader;
import android.util.AttributeSet;
import android.util.SparseArray;
import android.view.MotionEvent;
import android.view.View;

import com.pocketpad.app.haptics.HapticsHelper;
import com.pocketpad.app.net.ControllerClient;
import com.pocketpad.app.net.Protocol;

/**
 * Zero-steal, multi-touch native View rendering an ergonomic Xbox 360 layout.
 * Tracks every MotionEvent pointerId independently so sticks, triggers, bumpers,
 * D-Pad, and ABXY all operate simultaneously at 60-120 Hz.
 */
public class GamepadView extends View {

    private enum Target {
        LS, RS, DPAD, ABXY, LT, RT, LB, RB, L3, R3, BACK, START, GUIDE
    }

    private ControllerClient client;

    private final SparseArray<Target> pointerTargets = new SparseArray<>();
    private final SparseArray<PointF> pointerCoords = new SparseArray<>();

    // Current trigger drag start Y for smooth vertical analog sweep
    private int ltPointerId = -1;
    private float ltDownY = 0f;
    private int rtPointerId = -1;
    private float rtDownY = 0f;

    // Rendered state
    private int activeButtons = 0;
    private float lsUiX = 0f, lsUiY = 0f;
    private float rsUiX = 0f, rsUiY = 0f;
    private boolean lsActive = false, rsActive = false;
    private float ltValue = 0f, rtValue = 0f;

    // Layout geometry
    private final RectF ltRect = new RectF();
    private final RectF lbRect = new RectF();
    private final RectF rbRect = new RectF();
    private final RectF rtRect = new RectF();
    private final RectF l3Rect = new RectF();
    private final RectF r3Rect = new RectF();
    private final RectF backRect = new RectF();
    private final RectF startRect = new RectF();

    private final PointF lsCenter = new PointF();
    private final PointF rsCenter = new PointF();
    private float stickRadius = 100f;
    private float thumbRadius = 40f;
    private float stickMaxTravel = 60f;

    private final PointF dpadCenter = new PointF();
    private float dpadRadius = 90f;

    private final PointF abxyCenter = new PointF();
    private final PointF btnAPos = new PointF();
    private final PointF btnBPos = new PointF();
    private final PointF btnXPos = new PointF();
    private final PointF btnYPos = new PointF();
    private float abxyBtnRadius = 32f;

    private final PointF guideCenter = new PointF();
    private float guideRadius = 32f;

    // Reusable paints
    private final Paint bgPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint fillPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint strokePaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint glowPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint textPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint subTextPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Path dpadPath = new Path();

    public GamepadView(Context context) {
        super(context);
        init();
    }

    public GamepadView(Context context, AttributeSet attrs) {
        super(context, attrs);
        init();
    }

    private void init() {
        setClickable(true);
        setFocusable(true);
        strokePaint.setStyle(Paint.Style.STROKE);
        textPaint.setTextAlign(Paint.Align.CENTER);
        textPaint.setFakeBoldText(true);
        subTextPaint.setTextAlign(Paint.Align.CENTER);
        subTextPaint.setFakeBoldText(true);
    }

    public void setControllerClient(ControllerClient client) {
        this.client = client;
    }

    public void clearAllTouches() {
        pointerTargets.clear();
        pointerCoords.clear();
        ltPointerId = -1;
        rtPointerId = -1;
        recomputeAndDispatch();
    }

    @Override
    protected void onSizeChanged(int w, int h, int oldw, int oldh) {
        super.onSizeChanged(w, h, oldw, oldh);
        if (w <= 0 || h <= 0) return;

        bgPaint.setShader(new RadialGradient(
                w * 0.5f, h * 0.5f, Math.max(w, h) * 0.7f,
                Color.parseColor("#11192B"),
                Color.parseColor("#070B12"),
                Shader.TileMode.CLAMP
        ));

        float padX = w * 0.022f;
        float topY = h * 0.03f;
        float trigW = Math.max(96f, Math.min(180f, w * 0.115f));
        float trigH = Math.max(66f, Math.min(108f, h * 0.155f));
        float bmpW = Math.max(82f, Math.min(150f, w * 0.095f));
        float bmpH = Math.max(54f, Math.min(86f, h * 0.125f));
        float gap = w * 0.012f;

        ltRect.set(padX, topY, padX + trigW, topY + trigH);
        lbRect.set(ltRect.right + gap, topY + (trigH - bmpH) * 0.5f,
                ltRect.right + gap + bmpW, topY + (trigH + bmpH) * 0.5f);

        rtRect.set(w - padX - trigW, topY, w - padX, topY + trigH);
        rbRect.set(rtRect.left - gap - bmpW, topY + (trigH - bmpH) * 0.5f,
                rtRect.left - gap, topY + (trigH + bmpH) * 0.5f);

        stickRadius = Math.max(84f, Math.min(h * 0.225f, w * 0.105f));
        thumbRadius = stickRadius * 0.44f;
        stickMaxTravel = stickRadius - thumbRadius - 6f;

        lsCenter.set(w * 0.135f, h * 0.46f);
        dpadRadius = Math.max(76f, Math.min(h * 0.195f, w * 0.092f));
        dpadCenter.set(w * 0.295f, h * 0.74f);

        float l3W = Math.max(46f, stickRadius * 0.50f);
        float l3H = Math.max(32f, stickRadius * 0.34f);
        l3Rect.set(
                lsCenter.x + stickRadius * 0.88f,
                lsCenter.y + stickRadius * 0.48f,
                lsCenter.x + stickRadius * 0.88f + l3W,
                lsCenter.y + stickRadius * 0.48f + l3H
        );

        float abxySpread = Math.max(52f, Math.min(h * 0.145f, w * 0.068f));
        abxyBtnRadius = abxySpread * 0.58f;
        abxyCenter.set(w * 0.865f, h * 0.46f);
        btnYPos.set(abxyCenter.x, abxyCenter.y - abxySpread);
        btnAPos.set(abxyCenter.x, abxyCenter.y + abxySpread);
        btnXPos.set(abxyCenter.x - abxySpread, abxyCenter.y);
        btnBPos.set(abxyCenter.x + abxySpread, abxyCenter.y);

        rsCenter.set(w * 0.705f, h * 0.74f);
        r3Rect.set(
                rsCenter.x - stickRadius * 0.88f - l3W,
                rsCenter.y + stickRadius * 0.48f,
                rsCenter.x - stickRadius * 0.88f,
                rsCenter.y + stickRadius * 0.48f + l3H
        );

        float miniW = Math.max(54f, w * 0.055f);
        float miniH = Math.max(36f, h * 0.075f);
        backRect.set(w * 0.44f - miniW * 0.5f, h * 0.52f - miniH * 0.5f,
                w * 0.44f + miniW * 0.5f, h * 0.52f + miniH * 0.5f);
        startRect.set(w * 0.56f - miniW * 0.5f, h * 0.52f - miniH * 0.5f,
                w * 0.56f + miniW * 0.5f, h * 0.52f + miniH * 0.5f);

        guideRadius = Math.max(28f, Math.min(h * 0.075f, w * 0.036f));
        guideCenter.set(w * 0.50f, h * 0.74f);
    }

    @Override
    public boolean onTouchEvent(MotionEvent event) {
        int action = event.getActionMasked();
        boolean haptics = client == null || client.isHapticsEnabled();

        switch (action) {
            case MotionEvent.ACTION_DOWN:
            case MotionEvent.ACTION_POINTER_DOWN: {
                int idx = event.getActionIndex();
                int pid = event.getPointerId(idx);
                float x = event.getX(idx);
                float y = event.getY(idx);
                Target target = hitTest(x, y);
                if (target != null) {
                    pointerTargets.put(pid, target);
                    pointerCoords.put(pid, new PointF(x, y));
                    if (target == Target.LT && ltPointerId == -1) {
                        ltPointerId = pid;
                        ltDownY = y;
                    } else if (target == Target.RT && rtPointerId == -1) {
                        rtPointerId = pid;
                        rtDownY = y;
                    }
                    HapticsHelper.tapPulse(getContext(), haptics);
                    recomputeAndDispatch();
                }
                return true;
            }

            case MotionEvent.ACTION_MOVE: {
                boolean anyUpdated = false;
                for (int i = 0; i < event.getPointerCount(); i++) {
                    int pid = event.getPointerId(i);
                    if (pointerTargets.get(pid) != null) {
                        PointF p = pointerCoords.get(pid);
                        if (p == null) {
                            pointerCoords.put(pid, new PointF(event.getX(i), event.getY(i)));
                        } else {
                            p.set(event.getX(i), event.getY(i));
                        }
                        anyUpdated = true;
                    }
                }
                if (anyUpdated) {
                    recomputeAndDispatch();
                }
                return true;
            }

            case MotionEvent.ACTION_UP:
            case MotionEvent.ACTION_POINTER_UP: {
                int idx = event.getActionIndex();
                int pid = event.getPointerId(idx);
                pointerTargets.remove(pid);
                pointerCoords.remove(pid);
                if (pid == ltPointerId) ltPointerId = -1;
                if (pid == rtPointerId) rtPointerId = -1;
                recomputeAndDispatch();
                return true;
            }

            case MotionEvent.ACTION_CANCEL: {
                clearAllTouches();
                return true;
            }
        }
        return super.onTouchEvent(event);
    }

    private Target hitTest(float x, float y) {
        if (ltRect.contains(x, y)) return Target.LT;
        if (lbRect.contains(x, y)) return Target.LB;
        if (rbRect.contains(x, y)) return Target.RB;
        if (rtRect.contains(x, y)) return Target.RT;
        if (expandRect(l3Rect, 10f).contains(x, y)) return Target.L3;
        if (expandRect(r3Rect, 10f).contains(x, y)) return Target.R3;
        if (expandRect(backRect, 10f).contains(x, y)) return Target.BACK;
        if (expandRect(startRect, 10f).contains(x, y)) return Target.START;
        if (dist(x, y, guideCenter.x, guideCenter.y) <= guideRadius * 1.25f) return Target.GUIDE;
        if (dist(x, y, lsCenter.x, lsCenter.y) <= stickRadius * 1.15f) return Target.LS;
        if (dist(x, y, rsCenter.x, rsCenter.y) <= stickRadius * 1.15f) return Target.RS;
        if (dist(x, y, dpadCenter.x, dpadCenter.y) <= dpadRadius * 1.18f) return Target.DPAD;
        if (dist(x, y, abxyCenter.x, abxyCenter.y) <= (abxyCenter.y - btnYPos.y) + abxyBtnRadius * 1.35f) {
            return Target.ABXY;
        }
        return null;
    }

    private static RectF expandRect(RectF src, float pad) {
        return new RectF(src.left - pad, src.top - pad, src.right + pad, src.bottom + pad);
    }

    private static float dist(float x1, float y1, float x2, float y2) {
        float dx = x1 - x2;
        float dy = y1 - y2;
        return (float) Math.hypot(dx, dy);
    }

    private void recomputeAndDispatch() {
        float dz = client != null ? client.getDeadzone() : 0.08f;
        boolean analogTrig = client == null || client.isTriggerAnalogDrag();

        int nextButtons = 0;
        float nextLx = 0f, nextLy = 0f;
        float nextRx = 0f, nextRy = 0f;
        float nextLt = 0f, nextRt = 0f;
        boolean nextLsActive = false, nextRsActive = false;
        float nextLsUiX = 0f, nextLsUiY = 0f;
        float nextRsUiX = 0f, nextRsUiY = 0f;

        boolean lsHandled = false;
        boolean rsHandled = false;

        for (int i = 0; i < pointerTargets.size(); i++) {
            int pid = pointerTargets.keyAt(i);
            Target t = pointerTargets.valueAt(i);
            PointF p = pointerCoords.get(pid);
            if (p == null) continue;

            switch (t) {
                case LB:
                    nextButtons |= Protocol.BTN_LB;
                    break;
                case RB:
                    nextButtons |= Protocol.BTN_RB;
                    break;
                case L3:
                    nextButtons |= Protocol.BTN_L3;
                    break;
                case R3:
                    nextButtons |= Protocol.BTN_R3;
                    break;
                case BACK:
                    nextButtons |= Protocol.BTN_BACK;
                    break;
                case START:
                    nextButtons |= Protocol.BTN_START;
                    break;
                case GUIDE:
                    nextButtons |= Protocol.BTN_GUIDE;
                    break;

                case LT: {
                    float val;
                    if (!analogTrig) {
                        val = 1.0f;
                    } else if (pid == ltPointerId) {
                        float baseRatio = Math.max(0f, Math.min(1f, (ltDownY - ltRect.top) / ltRect.height()));
                        float baseVal = 0.35f + baseRatio * 0.65f;
                        float dragDelta = (p.y - ltDownY) / (ltRect.height() * 0.9f);
                        val = Math.max(0f, Math.min(1f, baseVal + dragDelta));
                    } else {
                        val = 1.0f;
                    }
                    if (val > nextLt) nextLt = val;
                    break;
                }

                case RT: {
                    float val;
                    if (!analogTrig) {
                        val = 1.0f;
                    } else if (pid == rtPointerId) {
                        float baseRatio = Math.max(0f, Math.min(1f, (rtDownY - rtRect.top) / rtRect.height()));
                        float baseVal = 0.35f + baseRatio * 0.65f;
                        float dragDelta = (p.y - rtDownY) / (rtRect.height() * 0.9f);
                        val = Math.max(0f, Math.min(1f, baseVal + dragDelta));
                    } else {
                        val = 1.0f;
                    }
                    if (val > nextRt) nextRt = val;
                    break;
                }

                case LS:
                    if (!lsHandled) {
                        lsHandled = true;
                        nextLsActive = true;
                        float[] res = computeStick(p.x, p.y, lsCenter, dz);
                        nextLx = res[0];
                        nextLy = res[1];
                        nextLsUiX = res[2];
                        nextLsUiY = res[3];
                    }
                    break;

                case RS:
                    if (!rsHandled) {
                        rsHandled = true;
                        nextRsActive = true;
                        float[] res = computeStick(p.x, p.y, rsCenter, dz);
                        nextRx = res[0];
                        nextRy = res[1];
                        nextRsUiX = res[2];
                        nextRsUiY = res[3];
                    }
                    break;

                case DPAD: {
                    float dx = p.x - dpadCenter.x;
                    float dy = p.y - dpadCenter.y;
                    if (Math.hypot(dx, dy) >= dpadRadius * 0.16f) {
                        double deg = Math.toDegrees(Math.atan2(dy, dx));
                        if (deg >= -67.5 && deg <= 67.5) nextButtons |= Protocol.BTN_D_RIGHT;
                        if (deg >= 22.5 && deg <= 157.5) nextButtons |= Protocol.BTN_D_DOWN;
                        if (deg >= 112.5 || deg <= -112.5) nextButtons |= Protocol.BTN_D_LEFT;
                        if (deg <= -22.5 && deg >= -157.5) nextButtons |= Protocol.BTN_D_UP;
                    }
                    break;
                }

                case ABXY: {
                    float hitR = abxyBtnRadius * 1.32f;
                    if (dist(p.x, p.y, btnAPos.x, btnAPos.y) <= hitR) nextButtons |= Protocol.BTN_A;
                    if (dist(p.x, p.y, btnBPos.x, btnBPos.y) <= hitR) nextButtons |= Protocol.BTN_B;
                    if (dist(p.x, p.y, btnXPos.x, btnXPos.y) <= hitR) nextButtons |= Protocol.BTN_X;
                    if (dist(p.x, p.y, btnYPos.x, btnYPos.y) <= hitR) nextButtons |= Protocol.BTN_Y;
                    break;
                }
            }
        }

        // Guard opposing D-Pad bits if multiple fingers touch opposite sides
        if ((nextButtons & Protocol.BTN_D_UP) != 0 && (nextButtons & Protocol.BTN_D_DOWN) != 0) {
            nextButtons &= ~(Protocol.BTN_D_UP | Protocol.BTN_D_DOWN);
        }
        if ((nextButtons & Protocol.BTN_D_LEFT) != 0 && (nextButtons & Protocol.BTN_D_RIGHT) != 0) {
            nextButtons &= ~(Protocol.BTN_D_LEFT | Protocol.BTN_D_RIGHT);
        }

        activeButtons = nextButtons;
        lsActive = nextLsActive;
        rsActive = nextRsActive;
        lsUiX = nextLsUiX;
        lsUiY = nextLsUiY;
        rsUiX = nextRsUiX;
        rsUiY = nextRsUiY;
        ltValue = nextLt;
        rtValue = nextRt;

        if (client != null) {
            client.updateAllInputs(nextButtons, nextLx, nextLy, nextRx, nextRy, nextLt, nextRt);
        }
        invalidate();
    }

    /** Returns [outX, outY (+up), uiX, uiY (+down)]. */
    private float[] computeStick(float px, float py, PointF center, float dz) {
        float dx = px - center.x;
        float dy = py - center.y;
        float travel = Math.max(1f, stickMaxTravel);
        float d = (float) Math.hypot(dx, dy);
        if (d > travel) {
            dx = dx / d * travel;
            dy = dy / d * travel;
        }
        float rawX = Math.max(-1f, Math.min(1f, dx / travel));
        // Invert screen Y so dragging UP emits +1.0 (PROTOCOL.md: +32767 up, -32768 down).
        float rawY = Math.max(-1f, Math.min(1f, -dy / travel));
        float mag = (float) Math.hypot(rawX, rawY);

        float outX = 0f, outY = 0f;
        float clampedDz = Math.max(0f, Math.min(0.45f, dz));
        if (mag > clampedDz && mag > 0f) {
            float scaled = Math.min(1f, (mag - clampedDz) / (1f - clampedDz));
            outX = (rawX / mag) * scaled;
            outY = (rawY / mag) * scaled;
        }
        return new float[]{outX, outY, dx / travel, dy / travel};
    }

    @Override
    protected void onDraw(Canvas canvas) {
        super.onDraw(canvas);
        canvas.drawRect(0, 0, getWidth(), getHeight(), bgPaint);

        boolean analogTrig = client == null || client.isTriggerAnalogDrag();
        drawTrigger(canvas, ltRect, "LT", ltValue, analogTrig, Color.parseColor("#818CF8"));
        drawTrigger(canvas, rtRect, "RT", rtValue, analogTrig, Color.parseColor("#EC4899"));

        drawBumper(canvas, lbRect, "LB", (activeButtons & Protocol.BTN_LB) != 0, Color.parseColor("#38BDF8"));
        drawBumper(canvas, rbRect, "RB", (activeButtons & Protocol.BTN_RB) != 0, Color.parseColor("#22C55E"));

        float dz = client != null ? client.getDeadzone() : 0.08f;
        drawStick(canvas, lsCenter, "L", lsUiX, lsUiY, lsActive, dz, Color.parseColor("#38BDF8"));
        drawStick(canvas, rsCenter, "R", rsUiX, rsUiY, rsActive, dz, Color.parseColor("#A855F7"));

        drawMiniPill(canvas, l3Rect, "L3", (activeButtons & Protocol.BTN_L3) != 0);
        drawMiniPill(canvas, r3Rect, "R3", (activeButtons & Protocol.BTN_R3) != 0);
        drawMiniPill(canvas, backRect, "BACK", (activeButtons & Protocol.BTN_BACK) != 0);
        drawMiniPill(canvas, startRect, "START", (activeButtons & Protocol.BTN_START) != 0);

        drawGuide(canvas, (activeButtons & Protocol.BTN_GUIDE) != 0);
        drawDpad(canvas);
        drawAbxy(canvas);
    }

    private void drawTrigger(Canvas canvas, RectF rect, String label, float value, boolean analog, int accent) {
        boolean active = value > 0.01f;
        fillPaint.setShader(null);
        fillPaint.setColor(Color.parseColor("#131B2C"));
        canvas.drawRoundRect(rect, 18f, 18f, fillPaint);

        if (value > 0f) {
            canvas.save();
            Path clip = new Path();
            clip.addRoundRect(rect, 18f, 18f, Path.Direction.CW);
            canvas.clipPath(clip);
            float fillTop = rect.bottom - rect.height() * Math.min(1f, value);
            fillPaint.setShader(new LinearGradient(
                    0, fillTop, 0, rect.bottom,
                    Color.argb(150, Color.red(accent), Color.green(accent), Color.blue(accent)),
                    Color.argb(70, Color.red(accent), Color.green(accent), Color.blue(accent)),
                    Shader.TileMode.CLAMP
            ));
            canvas.drawRect(rect.left, fillTop, rect.right, rect.bottom, fillPaint);
            fillPaint.setShader(null);
            canvas.restore();
        }

        strokePaint.setStrokeWidth(active ? 3.5f : 2.2f);
        strokePaint.setColor(active ? accent : Color.parseColor("#334155"));
        canvas.drawRoundRect(rect, 18f, 18f, strokePaint);

        textPaint.setColor(active ? Color.WHITE : Color.parseColor("#E2E8F0"));
        textPaint.setTextSize(rect.height() * 0.30f);
        canvas.drawText(label, rect.centerX(), rect.centerY() + (analog ? -2f : textPaint.getTextSize() * 0.35f), textPaint);

        if (analog) {
            subTextPaint.setColor(active ? Color.WHITE : Color.parseColor("#64748B"));
            subTextPaint.setTextSize(rect.height() * 0.19f);
            String sub = active ? (Math.round(value * 100) + "%") : "ANALOG";
            canvas.drawText(sub, rect.centerX(), rect.centerY() + rect.height() * 0.25f, subTextPaint);
        }
    }

    private void drawBumper(Canvas canvas, RectF rect, String label, boolean pressed, int accent) {
        fillPaint.setShader(null);
        fillPaint.setColor(pressed
                ? Color.argb(85, Color.red(accent), Color.green(accent), Color.blue(accent))
                : Color.parseColor("#172033"));
        canvas.drawRoundRect(rect, 16f, 16f, fillPaint);

        strokePaint.setStrokeWidth(pressed ? 3.2f : 2.2f);
        strokePaint.setColor(pressed ? accent : Color.parseColor("#334155"));
        canvas.drawRoundRect(rect, 16f, 16f, strokePaint);

        textPaint.setColor(pressed ? Color.WHITE : Color.parseColor("#CBD5E1"));
        textPaint.setTextSize(rect.height() * 0.36f);
        canvas.drawText(label, rect.centerX(), rect.centerY() + textPaint.getTextSize() * 0.35f, textPaint);
    }

    private void drawStick(Canvas canvas, PointF c, String label, float uiX, float uiY, boolean active, float dz, int accent) {
        fillPaint.setShader(new RadialGradient(
                c.x, c.y, stickRadius,
                Color.parseColor("#0A0E16"),
                Color.parseColor("#151C2C"),
                Shader.TileMode.CLAMP
        ));
        canvas.drawCircle(c.x, c.y, stickRadius, fillPaint);
        fillPaint.setShader(null);

        strokePaint.setStrokeWidth(active ? 3.5f : 2.2f);
        strokePaint.setColor(active ? accent : Color.parseColor("#2B364D"));
        canvas.drawCircle(c.x, c.y, stickRadius, strokePaint);

        // Crosshairs & deadzone
        strokePaint.setStrokeWidth(1.5f);
        strokePaint.setColor(Color.parseColor("#232D42"));
        canvas.drawLine(c.x - stickRadius + 12f, c.y, c.x + stickRadius - 12f, c.y, strokePaint);
        canvas.drawLine(c.x, c.y - stickRadius + 12f, c.x, c.y + stickRadius - 12f, strokePaint);

        if (dz > 0.01f) {
            strokePaint.setColor(Color.argb(55, Color.red(accent), Color.green(accent), Color.blue(accent)));
            canvas.drawCircle(c.x, c.y, stickMaxTravel * dz, strokePaint);
        }

        float tx = c.x + uiX * stickMaxTravel;
        float ty = c.y + uiY * stickMaxTravel;

        if (active) {
            glowPaint.setColor(Color.argb(68, Color.red(accent), Color.green(accent), Color.blue(accent)));
            canvas.drawCircle(tx, ty, thumbRadius + 10f, glowPaint);
        }

        fillPaint.setShader(new RadialGradient(
                tx - thumbRadius * 0.25f, ty - thumbRadius * 0.25f, thumbRadius,
                active ? Color.parseColor("#334155") : Color.parseColor("#273247"),
                Color.parseColor("#141B29"),
                Shader.TileMode.CLAMP
        ));
        canvas.drawCircle(tx, ty, thumbRadius, fillPaint);
        fillPaint.setShader(null);

        strokePaint.setStrokeWidth(active ? 3.2f : 2.2f);
        strokePaint.setColor(active ? accent : Color.parseColor("#475569"));
        canvas.drawCircle(tx, ty, thumbRadius, strokePaint);

        textPaint.setColor(active ? accent : Color.parseColor("#94A3B8"));
        textPaint.setTextSize(thumbRadius * 0.72f);
        canvas.drawText(label, tx, ty + textPaint.getTextSize() * 0.35f, textPaint);
    }

    private void drawMiniPill(Canvas canvas, RectF rect, String label, boolean pressed) {
        fillPaint.setShader(null);
        fillPaint.setColor(pressed ? Color.argb(95, 56, 189, 248) : Color.parseColor("#151E30"));
        canvas.drawRoundRect(rect, 14f, 14f, fillPaint);

        strokePaint.setStrokeWidth(pressed ? 2.8f : 1.8f);
        strokePaint.setColor(pressed ? Color.parseColor("#38BDF8") : Color.parseColor("#334155"));
        canvas.drawRoundRect(rect, 14f, 14f, strokePaint);

        textPaint.setColor(pressed ? Color.WHITE : Color.parseColor("#94A3B8"));
        textPaint.setTextSize(rect.height() * 0.36f);
        canvas.drawText(label, rect.centerX(), rect.centerY() + textPaint.getTextSize() * 0.36f, textPaint);
    }

    private void drawGuide(Canvas canvas, boolean pressed) {
        fillPaint.setShader(new RadialGradient(
                guideCenter.x, guideCenter.y, guideRadius,
                pressed ? Color.parseColor("#38BDF8") : Color.parseColor("#1E293B"),
                pressed ? Color.parseColor("#0284C7") : Color.parseColor("#0F172A"),
                Shader.TileMode.CLAMP
        ));
        canvas.drawCircle(guideCenter.x, guideCenter.y, guideRadius, fillPaint);
        fillPaint.setShader(null);

        strokePaint.setStrokeWidth(pressed ? 3.4f : 2.4f);
        strokePaint.setColor(pressed ? Color.WHITE : Color.parseColor("#38BDF8"));
        canvas.drawCircle(guideCenter.x, guideCenter.y, guideRadius, strokePaint);

        textPaint.setColor(pressed ? Color.parseColor("#080C14") : Color.parseColor("#38BDF8"));
        textPaint.setTextSize(guideRadius * 0.72f);
        canvas.drawText("PP", guideCenter.x, guideCenter.y + textPaint.getTextSize() * 0.35f, textPaint);
    }

    private void drawDpad(Canvas canvas) {
        fillPaint.setShader(null);
        fillPaint.setColor(Color.parseColor("#111827"));
        canvas.drawCircle(dpadCenter.x, dpadCenter.y, dpadRadius, fillPaint);

        strokePaint.setStrokeWidth(2.0f);
        strokePaint.setColor(Color.parseColor("#28334A"));
        canvas.drawCircle(dpadCenter.x, dpadCenter.y, dpadRadius, strokePaint);

        float armLen = dpadRadius * 0.86f;
        float halfW = dpadRadius * 0.29f;
        float cx = dpadCenter.x, cy = dpadCenter.y;

        dpadPath.reset();
        dpadPath.moveTo(cx - halfW, cy - armLen);
        dpadPath.lineTo(cx + halfW, cy - armLen);
        dpadPath.lineTo(cx + halfW, cy - halfW);
        dpadPath.lineTo(cx + armLen, cy - halfW);
        dpadPath.lineTo(cx + armLen, cy + halfW);
        dpadPath.lineTo(cx + halfW, cy + halfW);
        dpadPath.lineTo(cx + halfW, cy + armLen);
        dpadPath.lineTo(cx - halfW, cy + armLen);
        dpadPath.lineTo(cx - halfW, cy + halfW);
        dpadPath.lineTo(cx - armLen, cy + halfW);
        dpadPath.lineTo(cx - armLen, cy - halfW);
        dpadPath.lineTo(cx - halfW, cy - halfW);
        dpadPath.close();

        fillPaint.setColor(Color.parseColor("#1E293B"));
        canvas.drawPath(dpadPath, fillPaint);
        strokePaint.setStrokeWidth(2.0f);
        strokePaint.setColor(Color.parseColor("#475569"));
        canvas.drawPath(dpadPath, strokePaint);

        fillPaint.setColor(Color.argb(110, 56, 189, 248));
        if ((activeButtons & Protocol.BTN_D_UP) != 0) {
            canvas.drawRoundRect(cx - halfW + 3f, cy - armLen + 3f, cx + halfW - 3f, cy - halfW * 0.4f, 8f, 8f, fillPaint);
        }
        if ((activeButtons & Protocol.BTN_D_DOWN) != 0) {
            canvas.drawRoundRect(cx - halfW + 3f, cy + halfW * 0.4f, cx + halfW - 3f, cy + armLen - 3f, 8f, 8f, fillPaint);
        }
        if ((activeButtons & Protocol.BTN_D_LEFT) != 0) {
            canvas.drawRoundRect(cx - armLen + 3f, cy - halfW + 3f, cx - halfW * 0.4f, cy + halfW - 3f, 8f, 8f, fillPaint);
        }
        if ((activeButtons & Protocol.BTN_D_RIGHT) != 0) {
            canvas.drawRoundRect(cx + halfW * 0.4f, cy - halfW + 3f, cx + armLen - 3f, cy + halfW - 3f, 8f, 8f, fillPaint);
        }
    }

    private void drawAbxy(Canvas canvas) {
        drawFaceButton(canvas, btnYPos, "Y", Color.parseColor("#EAB308"), (activeButtons & Protocol.BTN_Y) != 0);
        drawFaceButton(canvas, btnXPos, "X", Color.parseColor("#3B82F6"), (activeButtons & Protocol.BTN_X) != 0);
        drawFaceButton(canvas, btnBPos, "B", Color.parseColor("#EF4444"), (activeButtons & Protocol.BTN_B) != 0);
        drawFaceButton(canvas, btnAPos, "A", Color.parseColor("#22C55E"), (activeButtons & Protocol.BTN_A) != 0);
    }

    private void drawFaceButton(Canvas canvas, PointF p, String label, int color, boolean pressed) {
        float r = pressed ? abxyBtnRadius * 0.93f : abxyBtnRadius;
        if (pressed) {
            glowPaint.setColor(Color.argb(120, Color.red(color), Color.green(color), Color.blue(color)));
            canvas.drawCircle(p.x, p.y, r + 10f, glowPaint);
        }

        fillPaint.setShader(new RadialGradient(
                p.x - r * 0.25f, p.y - r * 0.25f, r,
                pressed ? color : Color.parseColor("#273247"),
                pressed ? Color.argb(200, Color.red(color), Color.green(color), Color.blue(color)) : Color.parseColor("#131A28"),
                Shader.TileMode.CLAMP
        ));
        canvas.drawCircle(p.x, p.y, r, fillPaint);
        fillPaint.setShader(null);

        strokePaint.setStrokeWidth(pressed ? 3.5f : 2.6f);
        strokePaint.setColor(pressed ? Color.WHITE : color);
        canvas.drawCircle(p.x, p.y, r, strokePaint);

        textPaint.setColor(pressed ? Color.parseColor("#080C14") : color);
        textPaint.setTextSize(r * 0.85f);
        canvas.drawText(label, p.x, p.y + textPaint.getTextSize() * 0.35f, textPaint);
    }
}
