package net.lycro.stremio.tv;

import android.app.AlertDialog;
import android.content.SharedPreferences;
import android.text.InputFilter;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.TextView;
import org.json.JSONArray;
import org.json.JSONObject;
import java.util.*;

/** Viewer-local collections. Never persist stream URLs or metadata payloads beside a saved title. */
final class TVCollections {
    private final MainActivity app;
    private final SharedPreferences prefs;
    private static final String LIKED="liked";
    TVCollections(MainActivity app,SharedPreferences prefs) {
        this.app=app;
        this.prefs=prefs;
    }
    private String name(String key) {
        return LIKED.equals(key)?"Liked":prefs.getString("collection/"+key,"");
    }
    private List<String> keys() {
        List<String> all=new ArrayList<>();
        for(String key:prefs.getAll().keySet()) if(key.startsWith("collection/")) all.add(key.substring(11));
        Collections.sort(all,(a,b) -> name(a).compareToIgnoreCase(name(b)));
        return all;
    }
    private LinkedHashMap<String,JSONObject> read(String key) {
        LinkedHashMap<String,JSONObject> rows=new LinkedHashMap<>();
        try {
            JSONArray list=new JSONArray(prefs.getString("titles/"+key,"[]"));
            for(int i=0;i<list.length();i++) {
                JSONObject item=list.getJSONObject(i);
                rows.put(item.getString("id"),item);
            }
        } catch(Exception ignored) {}
        return rows;
    }
    private boolean toggle(String key,JSONObject title) {
        LinkedHashMap<String,JSONObject> list=read(key);
        String id=Account.id(title);
        boolean add=list.remove(id)==null;
        if (add) try { list.put(id,new JSONObject(title,new String[]{"id","name","type","poster"})); }
        catch (org.json.JSONException malformed) { return false; }
        prefs.edit().putString("titles/"+key,new JSONArray(list.values()).toString()).apply();
        return add;
    }
    void buttons(LinearLayout host,JSONObject title) {
        TextView liked=app.action(read(LIKED).containsKey(Account.id(title))?"✓  Liked":"Like",() -> {});
        liked.setOnClickListener(v -> liked.setText(toggle(LIKED,title)?"✓  Liked":"Like"));
        app.append(host,liked);
        app.append(host,app.action("Collections",() -> {
            List<String> keys=keys();
            String[] labels=new String[keys.size()+1];
            labels[0]="+  New collection";
            for (int i=0;i<keys.size();i++) {
                String key=keys.get(i);
                labels[i+1]=(read(key).containsKey(Account.id(title))?"✓  ":"+  ")+name(key);
            }
            new AlertDialog.Builder(app).setTitle("Add or remove title").setItems(labels,(d,i) -> {
                if (i==0) edit(null,title,null);
                else {
                    String key=keys.get(i-1);
                    app.toast((toggle(key,title)?"Added to ":"Removed from ")+name(key));
                }
            }).show();
        }));
    }
    private void edit(String existing,JSONObject first,Runnable refresh) {
        EditText field=new EditText(app);
        field.setHint("Collection name");
        field.setFilters(new InputFilter[]{new InputFilter.LengthFilter(42)});
        if(existing!=null) field.setText(name(existing));
        new AlertDialog.Builder(app).setTitle(existing==null?"New collection":"Rename collection")
                .setView(field).setNegativeButton("Cancel",null).setPositiveButton("Save",(d,i) -> {
                    String value=field.getText().toString().trim();
                    if(value.isEmpty()) return;
                    String key=existing==null?UUID.randomUUID().toString():existing;
                    prefs.edit().putString("collection/"+key,value).apply();
                    if(first!=null) toggle(key,first);
                    if(refresh!=null) refresh.run();
                    app.toast("Saved "+value);
                }).show();
    }
    void show() {
        LinearLayout body=app.page("Collections");
        LinearLayout rows=app.stack(false);
        Runnable refresh=new Runnable() {
            public void run() {
                rows.removeAllViews();
                List<String> ids=keys();
                ids.add(0,LIKED);
                for (String key:ids) {
                    LinearLayout line=app.stack(true);
                    List<JSONObject> titles=new ArrayList<>(read(key).values());
                    app.append(line,app.action(name(key)+"    ·    "+titles.size(),() -> {
                        LinearLayout list=app.page(name(key));
                        if (!titles.isEmpty()) app.append(list,app.action("Surprise me",() -> app.details(titles.get(new Random().nextInt(titles.size())))));
                        LinearLayout host=app.stack(false);
                        list.addView(host);
                        app.pagedPosters(host,new JSONArray(titles),0);
                    }));
                    if(!key.equals(LIKED)) {
                        app.append(line,app.action("Rename",() -> edit(key,null,this)));
                        app.append(line,app.action("Delete",() -> new AlertDialog.Builder(app).setTitle("Delete "+name(key)+"?")
                                .setMessage("This will remove the local collection from this profile.")
                                .setNegativeButton("Cancel",null).setPositiveButton("Delete",(d,i) -> {
                                    prefs.edit().remove("collection/"+key).remove("titles/"+key).apply();
                                    run();
                                }).show()));
                    }
                    app.append(rows,line);
                }
            }
        };
        app.append(body,app.action("+  New collection",() -> edit(null,null,refresh)));
        body.addView(rows);
        refresh.run();
    }
}
