package net.lycro.stremio.tv;

import android.graphics.Color;
import android.graphics.drawable.*;
import android.view.*;
import android.widget.*;

/** iPhone CinemaLayout dimensions, using density-independent pixels on TV. */
final class TVTheme {
    static final int SURFACE=0xff121212, CARD=0xff1c1c1e, SHEET=0xfa141414, SECONDARY=0xffb3b3b3,
        RED=0xffe50914, SELECTED=0xffb20710, GLASS=0xae000000, LINE=0x1fffffff;
    static GradientDrawable rounded(MainActivity app,int color,int radius,boolean focus) {
        GradientDrawable bg=new GradientDrawable();
        bg.setColor(color);
        bg.setCornerRadius(app.dp(radius));
        bg.setStroke(focus?app.dp(2):1,focus?RED:LINE);
        return bg;
    }
    static void glyph(MainActivity app,TextView button,int resource,int tint) {
        Drawable d=app.getDrawable(resource).mutate();
        d.setBounds(0,0,app.dp(17),app.dp(17));
        d.setTint(tint);
        button.setCompoundDrawables(d,null,null,null);
        button.setCompoundDrawablePadding(app.dp(5));
    }
    static TextView primary(MainActivity app,String label,Runnable run) {
        TextView b=app.action(label,run);
        b.setTextColor(Color.BLACK);
        b.setBackground(rounded(app,Color.WHITE,8,false));
        glyph(app,b,R.drawable.ic_play,Color.BLACK);
        b.setOnFocusChangeListener((view,focus) -> {
            view.setBackground(rounded(app,focus?SELECTED:Color.WHITE,8,focus));
            b.setTextColor(focus?Color.WHITE:Color.BLACK);
            glyph(app,b,R.drawable.ic_play,b.getCurrentTextColor());
        });
        return b;
    }
    static void progress(MainActivity app,LinearLayout dots,int index,int total) {
        dots.removeAllViews();
        for(int i=0;i<Math.min(total,5);i++) {
            View mark=new View(app);
            boolean active=i==index%5;
            mark.setBackground(rounded(app,active?Color.WHITE:0x66ffffff,3,false));
            LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(app.dp(active?19:5),app.dp(5));
            p.rightMargin=app.dp(5);
            dots.addView(mark,p);
        }
    }
    static void poster(MainActivity app,LinearLayout card,ImageView poster) {
        poster.setBackground(rounded(app,CARD,5,false));
        poster.setClipToOutline(true);
        card.setOnFocusChangeListener((v,f) -> {
            v.setBackground(f?rounded(app,0x45e50914,8,true):null);
            v.animate().scaleX(f?1.035f:1).scaleY(f?1.035f:1).setDuration(105).start();
        });
    }
    static void transition(View view) {
        view.setAlpha(0.25f);
        view.animate().alpha(1).setDuration(150).start();
    }
}
