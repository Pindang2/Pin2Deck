package com.pin2deck.nano;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.RectF;
import android.view.MotionEvent;
import android.view.View;

final class NanoScreen extends View {
    private static final int NO_POINTER = -1;
    private final NanoConnection connection;
    private final RectF bounds = new RectF();
    private final Paint paint = new Paint(Paint.FILTER_BITMAP_FLAG);
    private Bitmap frame;
    private int pointer = NO_POINTER;
    private long lastMove;
    private float lastX;
    private float lastY;

    NanoScreen(Context context, NanoConnection connection) {
        super(context);
        this.connection = connection;
        setContentDescription(context.getString(R.string.deck_pin2deck_dashboard));
    }

    void display(Bitmap bitmap) {
        boolean updateBounds = frame == null || frame.getWidth() != bitmap.getWidth() ||
                frame.getHeight() != bitmap.getHeight();
        frame = bitmap;
        if (updateBounds) fit();
        invalidate();
    }

    void clear() {
        pointer = NO_POINTER;
        frame = null;
        bounds.setEmpty();
        invalidate();
    }

    @Override protected void onSizeChanged(int width, int height, int oldWidth, int oldHeight) {
        finish("cancel");
        clear();
        connection.resize(width, height, getResources().getDisplayMetrics().density);
    }

    private void fit() {
        float scale = Math.min((float) getWidth() / frame.getWidth(),
                (float) getHeight() / frame.getHeight());
        float width = scale * frame.getWidth();
        float height = scale * frame.getHeight();
        float left = (getWidth() - width) / 2;
        float top = (getHeight() - height) / 2;
        bounds.set(left, top, left + width, top + height);
    }

    @Override protected void onDraw(Canvas canvas) {
        canvas.drawColor(NanoActivity.BACKGROUND);
        if (frame != null) canvas.drawBitmap(frame, null, bounds, paint);
    }

    @Override public boolean onTouchEvent(MotionEvent event) {
        int action = event.getActionMasked();
        if (action == MotionEvent.ACTION_DOWN) {
            if (frame == null || !bounds.contains(event.getX(), event.getY())) return false;
            pointer = event.getPointerId(0);
            lastMove = event.getEventTime();
            send("down", event.getX(), event.getY());
        } else if (pointer != NO_POINTER) {
            int index = event.findPointerIndex(pointer);
            if (action == MotionEvent.ACTION_CANCEL || index < 0) {
                finish("cancel");
            } else if (action == MotionEvent.ACTION_MOVE && event.getEventTime() - lastMove >= 25) {
                lastMove = event.getEventTime();
                send("move", event.getX(index), event.getY(index));
            } else if ((action == MotionEvent.ACTION_UP || action == MotionEvent.ACTION_POINTER_UP)
                    && event.getActionIndex() == index) {
                send("up", event.getX(index), event.getY(index));
                pointer = NO_POINTER;
                performClick();
            }
        }
        return true;
    }

    @Override public boolean performClick() {
        super.performClick();
        return true;
    }

    private void finish(String phase) {
        if (pointer == NO_POINTER) return;
        connection.touch(phase, lastX, lastY);
        pointer = NO_POINTER;
    }

    private void send(String phase, float x, float y) {
        lastX = clamp((x - bounds.left) / bounds.width());
        lastY = clamp((y - bounds.top) / bounds.height());
        connection.touch(phase, lastX, lastY);
    }

    private static float clamp(float value) {
        return Math.max(0, Math.min(1, value));
    }
}
