package net.lycro.stremio.tv;

import android.content.SharedPreferences;
import android.graphics.Color;
import android.graphics.drawable.GradientDrawable;
import android.os.Build;
import android.text.InputFilter;
import android.text.InputType;
import android.view.Gravity;
import android.view.View;
import android.widget.*;
import java.util.*;

/** Local viewer selection. Each viewer owns a preference file and separate vault entries. */
final class TVProfiles {
    private static final int[] COLORS={0xffc51932,0xff2269ce,0xff098273,0xff8045c9,0xffc96511,0xff10668e};
    private final MainActivity app;
    private final SharedPreferences roster;
    private final List<String> ids=new ArrayList<>();
    private final SessionStore lock=new SessionStore("profile-pin","pin-iv");

    TVProfiles(MainActivity app) {
        this.app=app;
        roster=app.getSharedPreferences("viewers",0);
        ids.add("tv");
        for(String id:roster.getString("order","").split(",")) {
            if(id.matches("viewer-[0-9a-f-]{36}") && !ids.contains(id)) ids.add(id);
        }
    }
    private SharedPreferences data(String id) {
        SharedPreferences p=app.getSharedPreferences(id,0);
        if(!id.equals("tv") && !id.equals(p.getString("viewer",""))) p.edit().putString("viewer",id).apply();
        return p;
    }
    private boolean locked(String id) { return roster.getBoolean("lock/"+id,false); }
    private String name(String id) { return roster.getString("name/"+id,"My profile"); }
    private void persist(SharedPreferences.Editor edit) {
        edit.putString("order",android.text.TextUtils.join(",",ids)).apply();
    }
    private int dp(int n) { return app.dp(n); }
    void start(boolean force) {
        if(!force && ids.size()==1 && !locked("tv") && !roster.getBoolean("ask",false)) open("tv");
        else picker();
    }
    private void open(String id) { app.openViewer(data(id),name(id)); }
    private void picker() {
        LinearLayout page=app.stack(false);
        page.setGravity(Gravity.CENTER);
        page.setBackground(new GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM,new int[]{0xff18191f,Color.BLACK}));
        page.addView(app.label("STREMIO",19,0xffff253c,true),-2,-2);
        TextView title=app.label("Who’s watching?",34,Color.WHITE,true);
        title.setPadding(0,dp(10),0,dp(19));
        page.addView(title,-2,-2);
        LinearLayout choices=app.stack(true);
        int size=ids.size()>4?90:110;
        for (String id:ids) {
            LinearLayout tile=app.stack(false);
            tile.setPadding(dp(9),dp(9),dp(9),dp(9));
            tile.setGravity(Gravity.CENTER);
            String name=name(id);
            TextView icon=app.label(name.substring(0,name.offsetByCodePoints(0,1)).toUpperCase(Locale.getDefault()),38,Color.WHITE,true);
            icon.setGravity(Gravity.CENTER);
            int color=roster.getInt("color/"+id,COLORS[0]);
            icon.setBackground(app.panel(color,false));
            tile.addView(icon,dp(size),dp(size));
            TextView caption=app.label(name,16,0xffb8b8bd,false);
            caption.setGravity(Gravity.CENTER);
            caption.setSingleLine();
            caption.setEllipsize(android.text.TextUtils.TruncateAt.END);
            tile.addView(caption,dp(size+6),dp(35));
            if(locked(id)) tile.addView(app.label("PIN",12,Color.LTGRAY,true));
            tile.setFocusable(true);
            tile.setClickable(true);
            tile.setOnClickListener(v -> unlock(id,() -> open(id)));
            tile.setOnFocusChangeListener((v,f) -> {
                icon.setBackground(app.panel(color,f));
                caption.setTextColor(f?Color.WHITE:0xffb8b8bd);
                tile.setScaleX(f?1.06f:1);
                tile.setScaleY(f?1.06f:1);
            });
            choices.addView(tile);
        }
        page.addView(choices,-2,-2);
        LinearLayout actions=app.stack(true);
        if(ids.size()<6) app.append(actions,app.action("+  Add profile",() -> edit(null)));
        app.append(actions,app.action("Manage profiles",() -> new Sheet.Builder(app)
                .setTitle("Manage profiles").setItems(names(),(dialog,i) -> {
                    String id=ids.get(i);
                    unlock(id,() -> edit(id));
                }).show()));
        actions.setPadding(0,dp(20),0,0); page.addView(actions,-2,-2);
        View first=actions.getChildAt(0);
        first.setId(View.generateViewId());
        choices.getChildAt(0).setNextFocusDownId(first.getId());
        app.presentPicker(page);
        choices.getChildAt(0).requestFocus();
    }
    private String[] names() {
        String[] names=new String[ids.size()];
        for(int i=0;i<ids.size();i++) names[i]=name(ids.get(i));
        return names;
    }
    private Field input(String hint,boolean pin) {
        Field field=new Field(app);
        field.setHint(hint);
        field.setSingleLine(true);
        field.setSaveEnabled(false);
        field.setInputType(pin?InputType.TYPE_CLASS_NUMBER|InputType.TYPE_NUMBER_VARIATION_PASSWORD:InputType.TYPE_CLASS_TEXT);
        field.setFilters(new InputFilter[]{new InputFilter.LengthFilter(pin?4:22)});
        return field;
    }
    private void unlock(String id,Runnable action) {
        if (!locked(id)) { action.run(); return; }
        Field field=input("4-digit PIN",true);
        Sheet dialog=new Sheet.Builder(app).setTitle(name(id)).setView(field)
                .setPositiveButton("Unlock",null).setNegativeButton("Back",null).show();
        dialog.getButton(-1).setOnClickListener(v -> {
            String pin=field.getText().toString();
            field.setText("");
            if (!pin.matches("[0-9]{4}") || !pin.equals(lock.load(data(id)))) {
                field.setError("Check the PIN");
                v.setEnabled(false);
                v.postDelayed(() -> v.setEnabled(true),1800);
                return;
            }
            dialog.dismiss();
            action.run();
        });
    }
    private void edit(String existing) {
        boolean create=existing==null;
        String id=create?"viewer-"+UUID.randomUUID():existing;
        LinearLayout body=app.stack(false);
        body.setPadding(dp(22),dp(5),dp(22),dp(5));
        Field field=input("Profile name",false);
        if(!create) field.setText(name(id));
        body.addView(field);
        int[] color={roster.getInt("color/"+id,COLORS[ids.size()%COLORS.length])};
        TextView badge=app.action("Change color",() -> {});
        badge.setOnFocusChangeListener((v,f) -> v.setBackground(app.panel(color[0],f)));
        badge.setBackground(app.panel(color[0],false));
        badge.setOnClickListener(v -> {
            int i=0;
            while(i<COLORS.length && color[0]!=COLORS[i]) i++;
            color[0]=COLORS[(i+1)%COLORS.length];
            badge.setBackground(app.panel(color[0],true));
        });
        app.append(body,badge);
        Field pin=input(locked(id)?"New PIN or leave blank":"Optional 4-digit PIN",true);
        if (Build.VERSION.SDK_INT>=23) body.addView(pin);
        TextView clear=app.action("Remove PIN",() -> {});
        clear.setOnClickListener(v -> { clear.setSelected(!clear.isSelected());clear.setText(clear.isSelected()?"✓  Remove PIN":"Remove PIN"); });
        clear.setText("Remove PIN");
        if (locked(id)) body.addView(clear);
        Sheet.Builder builder=new Sheet.Builder(app).setTitle(create?"Add profile":"Edit profile").setView(body)
                .setNegativeButton("Cancel",null).setPositiveButton("Save",null);
        if(!create && !id.equals("tv")) builder.setNeutralButton("Delete",(d,w) -> confirmDelete(id));
        Sheet dialog=builder.show();
        View save=dialog.getButton(Sheet.BUTTON_POSITIVE);
        if(save.getId()==View.NO_ID) save.setId(View.generateViewId());
        View last=locked(id)?clear:Build.VERSION.SDK_INT>=23?pin:badge;
        last.setNextFocusDownId(save.getId());
        field.requestFocus();
        dialog.getButton(-1).setOnClickListener(v -> {
            String value=field.getText().toString().trim(), secret=pin.getText().toString();
            if(value.isEmpty()) { field.setError("Enter a name"); return; }
            for(String other:ids) if(!id.equals(other) && name(other).equalsIgnoreCase(value)) { field.setError("Name already in use"); return; }
            SharedPreferences.Editor edit=roster.edit();
            if(clear.isSelected()) {
                lock.clear(data(id));
                edit.remove("lock/"+id);
            } else if(!secret.isEmpty()) {
                if(!secret.matches("[0-9]{4}")) { pin.setError("Use four digits"); return; }
                if(!lock.save(data(id),secret)) {
                    if(!create) roster.edit().remove("lock/"+id).apply();
                    pin.setError("Unable to save the PIN. This viewer is unlocked.");
                    return;
                }
                edit.putBoolean("lock/"+id,true);
            }
            if(create) ids.add(id);
            persist(edit.putString("name/"+id,value).putInt("color/"+id,color[0]));
            dialog.dismiss();
            picker();
        });
    }
    private void confirmDelete(String id) {
        new Sheet.Builder(app).setTitle("Delete "+name(id)+"?")
            .setMessage("This clears the profile and its settings from this TV. The Stremio account stays intact.")
            .setNegativeButton("Cancel",null).setPositiveButton("Delete",(d,w) -> {
                SharedPreferences p=data(id);
                String key=SessionStore.ACCOUNT.load(p);
                if(key!=null) app.revokeSession(key);
                for(SessionStore store:new SessionStore[]{lock,SessionStore.ACCOUNT,SessionStore.SOURCE,SessionStore.MDB,SessionStore.OMDB}) store.clear(p);
                TVDownloads.clear(app,p);
                p.edit().clear().apply();
                ids.remove(id);
                persist(roster.edit().remove("name/"+id).remove("lock/"+id).remove("color/"+id));
                picker();
            }).show();
    }
}
