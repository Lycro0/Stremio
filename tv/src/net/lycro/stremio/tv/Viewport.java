package net.lycro.stremio.tv;

import android.graphics.Rect;
import android.view.*;
import android.widget.*;

/** Observe the containing scroll surface only while this content is attached. */
final class Viewport implements View.OnAttachStateChangeListener,ViewTreeObserver.OnScrollChangedListener,Runnable {
    private final View target;
    private final Runnable update;
    private boolean queued;
    Viewport(View target,Runnable update) {
        this.target=target;
        this.update=update;
        target.addOnAttachStateChangeListener(this);
        target.addOnLayoutChangeListener((v,l,t,r,b,ol,ot,or,ob) -> schedule());
        if(target.isAttachedToWindow()) onViewAttachedToWindow(target);
    }
    public void onViewAttachedToWindow(View v) {
        v.getViewTreeObserver().addOnScrollChangedListener(this);
        schedule();
    }
    public void onViewDetachedFromWindow(View v) {
        v.getViewTreeObserver().removeOnScrollChangedListener(this);
        v.removeCallbacks(this);
        queued=false;
    }
    public void onScrollChanged() { schedule(); }
    void schedule() {
        if(queued || !target.isAttachedToWindow()) return;
        queued=true;
        target.postOnAnimation(this);
    }
    public void run() {
        queued=false;
        if(target.isShown()) update.run();
    }
    // Scroll each axis independently. A horizontal rail often consumes the
    // default request before its parent has brought the whole row into view.
    static void reveal(View item,int inset) {
        if(!item.isFocused() || !item.isShown()) return;
        Rect box=new Rect();
        for(ViewParent p=item.getParent();p instanceof ViewGroup;p=p.getParent()) {
            boolean vertical=p instanceof ScrollView;
            if(!vertical && !(p instanceof HorizontalScrollView)) continue;
            ViewGroup host=(ViewGroup)p;
            item.getDrawingRect(box);
            host.offsetDescendantRectToMyCoords(item,box);
            int delta=vertical?Browsing.shift(box.top-host.getScrollY(),box.height(),host.getHeight(),inset)
                    :Browsing.shift(box.left-host.getScrollX(),box.width(),host.getWidth(),inset);
            if(delta!=0) host.scrollBy(vertical?0:delta,vertical?delta:0);
        }
    }
}
