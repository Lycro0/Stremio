package net.lycro.stremio.tv;

import android.graphics.*;
import android.view.ViewTreeObserver;
import android.widget.ImageView;

/** Paint resume progress over the actual poster. Episode stills are loaded only near the viewport. */
final class TileArtwork extends ImageView implements ViewTreeObserver.OnScrollChangedListener {
    private final MainActivity app;
    private final Rect visible=new Rect();
    private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);
    private final String still;
    private final float progress;
    TileArtwork(MainActivity owner,String url,float fraction) {
        super(owner);
        app=owner;
        still=url;
        progress=fraction;
        setScaleType(ScaleType.CENTER_CROP);
        setBackground(TVTheme.rounded(app,TVTheme.CARD,5,false));
        setClipToOutline(true);
    }
    @Override protected void onAttachedToWindow() {
        super.onAttachedToWindow();
        if(still!=null) {
            getViewTreeObserver().addOnScrollChangedListener(this);
            post(this::onScrollChanged);
        }
    }
    @Override public void onScrollChanged() {
        if(!isAttachedToWindow() || app.isDestroyed() || still==null) return;
        if(getGlobalVisibleRect(visible)) {
            if(getTag()==null) app.artwork(this,still,350);
        } else if(getTag()!=null) {
            setTag(null);
            setImageDrawable(null);
        }
    }
    @Override protected void onDetachedFromWindow() {
        if(still!=null) {
            if(getViewTreeObserver().isAlive()) getViewTreeObserver().removeOnScrollChangedListener(this);
            setTag(null);
            setImageDrawable(null);
        }
        super.onDetachedFromWindow();
    }
    @Override protected void onDraw(Canvas canvas) {
        super.onDraw(canvas);
        if(progress<=0) return;
        int left=app.dp(6),y=getHeight()-app.dp(7);
        paint.setStrokeCap(Paint.Cap.ROUND);
        paint.setStrokeWidth(app.dp(3));
        paint.setColor(0x88ffffff);
        canvas.drawLine(left,y,getWidth()-left,y,paint);
        paint.setColor(TVTheme.RED);
        canvas.drawLine(left,y,left+(getWidth()-2*left)*progress,y,paint);
    }
}
