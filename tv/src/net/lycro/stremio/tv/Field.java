package net.lycro.stremio.tv;

import android.graphics.Color;
import android.text.InputType;
import android.view.Gravity;
import android.view.KeyEvent;
import android.widget.*;

/** TV field with inline hardware input and a remote-operated keyboard. */
final class Field extends TextView {
    private final MainActivity app;
    private boolean secret,numeric;
    private OnEditorActionListener submit;
    Field(MainActivity owner) {
        super(owner);
        app=owner;
        setFocusable(true);
        setTextColor(Color.WHITE);
        setHintTextColor(0xffb5b5bf);
        setTextSize(17);
        setSingleLine(true);
        setPadding(app.dp(14),app.dp(10),app.dp(14),app.dp(10));
        setBackground(app.panel(0xff25252b,false));
        setOnFocusChangeListener((v,f) -> setBackground(app.panel(0xff24242b,f)));
        setOnClickListener(v -> keyboard());
        setLongClickable(false);
        setSaveEnabled(false);
    }
    @Override public void setInputType(int type) {
        numeric=(type & InputType.TYPE_MASK_CLASS)==InputType.TYPE_CLASS_NUMBER;
        secret=(type & InputType.TYPE_MASK_VARIATION)==(numeric?InputType.TYPE_NUMBER_VARIATION_PASSWORD:InputType.TYPE_TEXT_VARIATION_PASSWORD);
        setTransformationMethod(secret?android.text.method.PasswordTransformationMethod.getInstance():null);
    }
    @Override public void onInitializeAccessibilityNodeInfo(android.view.accessibility.AccessibilityNodeInfo info) {
        super.onInitializeAccessibilityNodeInfo(info);
        if(secret) {
            info.setPassword(true);
            info.setText(getText().length()==0?getHint():"••••");
        }
    }
    @Override public void setOnEditorActionListener(OnEditorActionListener listener) { submit=listener; }
    @Override public void setError(CharSequence error) { app.toast(error.toString());requestFocus(); }
    private void enter(String key) {
        String text=getText().toString();
        if(key.equals("⌫")) setText(text.isEmpty()?"":text.substring(0,text.offsetByCodePoints(text.length(),-1)));
        else if(!numeric || key.matches("[0-9]")) setText(text+key);
    }
    @Override public boolean onKeyDown(int code,KeyEvent event) {
        if(code==KeyEvent.KEYCODE_DEL) { enter("⌫");return true; }
        if(code==KeyEvent.KEYCODE_ENTER && submit!=null) return submit.onEditorAction(this,0,event);
        int ch=event.getUnicodeChar();
        if(ch>=32 && Character.isValidCodePoint(ch)) { enter(new String(Character.toChars(ch)));return true; }
        return super.onKeyDown(code,event);
    }
    private void keyboard() {
        LinearLayout panel=app.stack(false);
        TextView read=app.label("",17,Color.WHITE,true);
        read.setSingleLine();
        read.setGravity(Gravity.END);
        app.append(panel,read);
        Runnable echo=() -> read.setText(secret?getText().toString().replaceAll(".","•"):getText());
        echo.run();
        boolean[] upper={false};
        String[] keys=numeric?new String[]{"12345","67890"}:new String[]{"1234567890","qwertyuiop","asdfghjkl@","zxcvbnm.-_","!#$%&*+/:?","=,;()[]{}|","~^`'<>\"\\"};
        for(String line:keys) {
            LinearLayout row=app.stack(true);
            panel.addView(row);
            for(char ch:line.toCharArray()) {
                TextView key=app.action(String.valueOf(ch),() -> {
                    enter(String.valueOf(upper[0]?Character.toUpperCase(ch):ch));echo.run();
                });
                key.setMinHeight(0);
                key.setPadding(0,0,0,0);
                LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(0,app.dp(34),1);
                p.setMargins(2,2,2,2);
                row.addView(key,p);
            }
        }
        LinearLayout edit=app.stack(true);
        if(!numeric) {
            app.append(edit,app.action("Shift",() -> {
                upper[0]=!upper[0];
                for(int i=1;i<=keys.length;i++) {
                    LinearLayout row=(LinearLayout)panel.getChildAt(i);
                    for(int j=0;j<row.getChildCount();j++) ((TextView)row.getChildAt(j)).setAllCaps(upper[0]);
                }
            }));
            app.append(edit,app.action("Space",() -> { enter(" ");echo.run(); }));
        }
        app.append(edit,app.action("⌫",() -> { enter("⌫");echo.run(); }));
        app.append(edit,app.action("Clear",() -> { setText("");echo.run(); }));
        panel.addView(edit);
        new Sheet.Builder(app).setTitle(getHint()==null?"Type":getHint().toString()).setView(panel)
                .setPositiveButton("Done",(d,i) -> { if(submit!=null) submit.onEditorAction(this,0,null); }).show();
    }
}
