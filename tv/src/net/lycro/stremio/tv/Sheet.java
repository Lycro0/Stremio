package net.lycro.stremio.tv;

import android.graphics.Color;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.view.ViewGroup;
import android.widget.*;
import java.util.ArrayList;

/** In-scene overlay. Only the top sheet participates in remote focus search. */
final class Sheet extends FrameLayout {
    static final int BUTTON_POSITIVE=-1;
    interface Choice { void click(Sheet sheet,int index); }
    private final MainActivity app;
    private final View previous;
    private final ViewGroup underneath;
    private final int focusMode;
    private final View[] buttons=new View[4];
    private final LinearLayout content;
    private Runnable cleanup;
    private final ArrayList<View> choices=new ArrayList<>();
    // ScrollView normally scrolls half a page without moving focus on a long
    // jump. Keep each remote press tied to one actual choice instead.
    boolean navigate(KeyEvent event) {
        int key=event.getKeyCode();
        if(choices.isEmpty() || (key!=KeyEvent.KEYCODE_DPAD_UP && key!=KeyEvent.KEYCODE_DPAD_DOWN)) return false;
        if(event.getAction()!=KeyEvent.ACTION_DOWN) return true;
        int current=choices.indexOf(findFocus());
        int next=current<0?0:current+(key==KeyEvent.KEYCODE_DPAD_UP?-1:1);
        View target=choices.get(Math.max(0,Math.min(choices.size()-1,next)));
        if(!target.requestFocus()) target.requestFocusFromTouch();
        Viewport.reveal(target,app.dp(12));
        return true;
    }
    interface Correction { int apply(int change); }
    static void timing(MainActivity app,String label,int initial,Correction correction,Runnable close) {
        Sheet sheet=new Sheet(app);
        sheet.cleanup=close;
        sheet.setBackgroundColor(Color.TRANSPARENT);
        app.controls.hide();
        LinearLayout row=sheet.content;
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setGravity(Gravity.CENTER);
        row.setPadding(app.dp(12),app.dp(4),app.dp(4),app.dp(4));
        LayoutParams bounds=(LayoutParams)sheet.getChildAt(0).getLayoutParams();
        bounds.gravity=Gravity.BOTTOM|Gravity.CENTER_HORIZONTAL;
        bounds.setMargins(0,0,0,app.dp(16));
        sheet.getChildAt(0).setLayoutParams(bounds);
        TextView value=app.label(label+"   "+initial+" ms",15,Color.WHITE,true);
        value.setGravity(Gravity.CENTER);
        row.addView(value,new LinearLayout.LayoutParams(0,-2,1));
        for(int step:new int[]{-50,0,50}) {
            TextView button=app.action(step==0?"Reset":step<0?"−50 ms":"+50 ms",() -> {
                int ms=correction.apply(step);
                value.setText(label+"   "+(ms>0?"+":"")+ms+" ms");
            });
            app.append(row,button);
        }
        app.append(row,app.action("Done",sheet::dismiss));
        if(!row.getChildAt(2).requestFocus()) row.getChildAt(2).requestFocusFromTouch();
    }
    View getButton(int index) { return buttons[-index]; }

    private Sheet(MainActivity owner) {
        super(owner);
        app=owner;
        previous=owner.getCurrentFocus();
        underneath=(ViewGroup)(app.sheets.isEmpty()?app.root.getChildAt(0):app.sheets.getLast());
        focusMode=underneath.getDescendantFocusability();
        underneath.setDescendantFocusability(FOCUS_BLOCK_DESCENDANTS);
        app.sheets.add(this);
        setBackgroundColor(0x99000000);
        setOnClickListener(v -> dismiss());
        setFocusable(false);
        ScrollView scroll=new ScrollView(app);
        scroll.setSmoothScrollingEnabled(false);
        scroll.setOverScrollMode(OVER_SCROLL_NEVER);
        scroll.setVerticalScrollBarEnabled(false);
        scroll.setFocusable(false);
        scroll.setBackground(app.panel(TVTheme.SHEET,false));
        content=app.stack(false);
        content.setClickable(true);
        content.setFocusable(false);
        content.setPadding(app.dp(24),app.dp(16),app.dp(16),app.dp(16));
        scroll.addView(content);
        LayoutParams params=new LayoutParams(Math.min(app.dp(542),app.getResources().getDisplayMetrics().widthPixels-app.dp(60)),-2,Gravity.CENTER);
        params.setMargins(0,app.dp(32),0,app.dp(32));
        addView(scroll,params);
        app.root.addView(this,-1,-1);
        scroll.setAlpha(0f);
        scroll.animate().alpha(1f).setDuration(125).start();
    }
    void dismiss() {
        if(app.sheets.peekLast()!=this) return;
        app.sheets.removeLast();
        if(cleanup!=null) cleanup.run();
        app.root.removeView(this);
        underneath.setDescendantFocusability(focusMode);
        if(previous!=null && previous.isShown() && !previous.requestFocus()) previous.requestFocusFromTouch();
        if(app.controls!=null) app.controls.reveal();
    }
    static final class Builder {
        final MainActivity app;
        String title="",message="";
        View custom;
        String[] items;
        int selected=-1;
        Choice choose;
        final String[] labels=new String[4];
        final Choice[] actions=new Choice[4];
        Builder(MainActivity app) { this.app=app; }
        Builder setTitle(String value) { title=value;return this; }
        Builder setMessage(String value) { message=value;return this; }
        Builder setView(View value) { custom=value;return this; }
        Builder setItems(String[] values,Choice fn) { items=values;choose=fn;return this; }
        Builder setSingleChoiceItems(String[] values,int i,Choice fn) { selected=i;return setItems(values,fn); }
        Builder setPositiveButton(String value,Choice fn) { labels[1]=value;actions[1]=fn;return this; }
        Builder setNegativeButton(String value,Choice fn) { labels[2]=value;actions[2]=fn;return this; }
        Builder setNeutralButton(String value,Choice fn) { labels[3]=value;actions[3]=fn;return this; }
        Sheet show() {
            Sheet sheet=new Sheet(app);
            boolean list=items!=null && custom==null;
            LinearLayout content=sheet.content;
            app.append(content,app.label(title,21,Color.WHITE,true));
            if(!message.isEmpty()) app.append(content,app.label(message,15,0xffdedee2,false));
            if(custom!=null) app.append(content,custom);
            View first=null;
            for(int i=0;items!=null && i<items.length;i++) {
                int j=i;
                TextView row=app.action((i==selected?"✓    ":"")+items[i],() -> {
                    sheet.dismiss();
                    choose.click(sheet,j);
                });
                row.setGravity(Gravity.START|Gravity.CENTER_VERTICAL);
                app.append(content,row);
                if(list) {
                    sheet.choices.add(row);
                    if(i==0) first=row;
                }
                if(i==selected) first=row;
            }
            LinearLayout bar=app.stack(true);
            for(int i=1;i<=3;i++) {
                if(labels[i]==null) continue;
                int j=i;
                sheet.buttons[i]=app.action(labels[i],() -> {
                    sheet.dismiss();
                    if(actions[j]!=null) actions[j].click(sheet,-j);
                });
                if(list) sheet.choices.add(sheet.buttons[i]);
                app.append(bar,sheet.buttons[i]);
            }
            if(bar.getChildCount()>0) app.append(content,bar);
            if(first==null) {
                ArrayList<View> candidates=content.getFocusables(FOCUS_FORWARD);
                if(!candidates.isEmpty()) first=candidates.get(0);
            }
            // Acquire the actual row even on launchers initially in touch mode.
            // Keeping it focusable-in-touch-mode would swallow the first tap.
            if(first!=null && !first.requestFocus()) first.requestFocusFromTouch();
            return sheet;
        }
    }
}
