package net.lycro.stremio.tv;

import android.graphics.*;
import android.view.*;

/** Red played portion, gray read-ahead, custom focus and time bubble. */
final class Timeline extends View {
    private final MainActivity app;
    private final FilmSurface video;
    private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);
    private final RectF bubble=new RectF();
    final Scrub scrub=new Scrub();
    private final Runnable wake;
    private int position,total,buffer;
    private final ScrubPreview thumbnail;
    private final int[] coords=new int[2];
    private void point() {
        getLocationInWindow(coords);
        thumbnail.point(scrub.value(),coords[0]+x(scrub.value()),coords[1]);
    }
    Timeline(MainActivity owner,FilmSurface media,Runnable reveal,ScrubPreview preview) {
        super(owner);
        app=owner;
        video=media;
        wake=reveal;thumbnail=preview;
        setFocusable(true);
        setClickable(true);
        setContentDescription("Seek");
        setOnFocusChangeListener((v,f) -> { if(!f) cancel();invalidate(); });
        setOnClickListener(v -> commit());
    }
    void refresh() {
        int ms=video.getCurrentPosition(),duration=video.getDuration(),ahead=(int)video.engine.getBufferedPosition();
        if(ms==position && duration==total && ahead==buffer) return;
        position=ms;total=duration;buffer=ahead;
        invalidate();
    }
    void move(int direction,long now) {
        scrub.move(direction,now,video.getCurrentPosition(),video.getDuration());
        point();
        setContentDescription("Seek to "+TVPlayback.time(scrub.value()));
        invalidate();
    }
    void cancel() { thumbnail.reset();scrub.finish();setContentDescription("Seek");invalidate(); }
    void commit() {
        thumbnail.reset();
        int target=scrub.finish();
        if(target>=0) {
            android.util.Log.i("StremioTransport","Commit scrub "+target);
            video.seek(target,true);
        }
        setContentDescription("Seek");
        invalidate();
    }
    @Override public boolean onTouchEvent(MotionEvent e) {
        wake.run();
        int action=e.getActionMasked();
        if(action==MotionEvent.ACTION_CANCEL) { cancel();return true; }
        if(action==MotionEvent.ACTION_DOWN) getParent().requestDisallowInterceptTouchEvent(true);
        scrub.point((e.getX()-app.dp(6))/Math.max(1,getWidth()-app.dp(12)),video.getDuration());
        if(action==MotionEvent.ACTION_UP) performClick();else point();
        invalidate();
        return true;
    }
    private float x(int ms) { return app.dp(6)+(getWidth()-app.dp(12))*TVPlayback.progress(ms,total)/10000f; }
    @Override protected void onDraw(Canvas c) {
        float y=getHeight()-app.dp(14),left=app.dp(6);
        int shown=scrub.active()?scrub.value():position;
        paint.setStrokeCap(Paint.Cap.ROUND);
        paint.setStrokeWidth(app.dp(isFocused()?4:2));
        paint.setColor(0x60ffffff);
        c.drawLine(left,y,getWidth()-left,y,paint);
        paint.setColor(0x95ffffff);
        c.drawLine(left,y,x(buffer),y,paint);
        paint.setColor(0xffee1533);
        c.drawLine(left,y,x(shown),y,paint);
        c.drawCircle(x(shown),y,app.dp(isFocused()?7:4),paint);
        if(scrub.active() || isFocused()) {
            paint.setColor(Color.WHITE);
            c.drawCircle(x(shown),y,app.dp(3),paint);
            String time=TVPlayback.time(shown);
            paint.setTextSize(app.dp(14));
            paint.setTextAlign(Paint.Align.CENTER);
            float half=paint.measureText(time)/2+app.dp(10);
            float center=Math.min(getWidth()-half,Math.max(half,x(shown)));
            bubble.set(center-half,0,center+half,app.dp(26));
            paint.setColor(0xdd202024);
            c.drawRoundRect(bubble,app.dp(6),app.dp(6),paint);
            paint.setColor(Color.WHITE);
            c.drawText(time,center,app.dp(18),paint);
        }
    }
}
