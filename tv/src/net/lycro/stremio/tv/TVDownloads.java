package net.lycro.stremio.tv;

import android.app.AlertDialog;
import android.content.SharedPreferences;
import android.text.format.Formatter;
import android.widget.LinearLayout;
import android.widget.TextView;
import org.json.JSONObject;
import java.util.*;
import java.io.File;
import java.util.concurrent.ExecutorService;

final class TVDownloads {
    private static final String PREFIX="download/";
    private final MainActivity app;
    private final SharedPreferences prefs;
    private final ExecutorService io;
    private final File folder;
    private OfflineFile active;
    private String label;
    private Runnable refresh;

    private static File directory(MainActivity app,SharedPreferences prefs) {
        String viewer=prefs.getString("viewer","tv");
        if(!viewer.matches("tv|viewer-[0-9a-f-]{36}")) throw new IllegalStateException();
        return new File(app.getFilesDir(),"videos-"+viewer);
    }
    static void clear(MainActivity app,SharedPreferences prefs) {
        File root=directory(app,prefs);
        File[] files=root.listFiles();
        if(files!=null) for(File f:files) f.delete();
        root.delete();
    }
    TVDownloads(MainActivity app,SharedPreferences prefs,ExecutorService io) {
        this.app=app;
        this.prefs=prefs;
        this.io=io;
        folder=directory(app,prefs);
        folder.mkdirs();
        File[] files=folder.listFiles();
        if(files!=null) for(File f:files) {
            if(f.getName().endsWith(".part") || !prefs.contains(PREFIX+f.getName())) f.delete();
        }
    }
    void cancel() { if(active!=null) active.cancelled=true; }
    private String size(long bytes) { return Formatter.formatFileSize(app,bytes); }
    void offer(String url,JSONObject title,String video,String caption) {
        if(active!=null) { app.toast("A download is already running. Open My List › Downloads."); return; }
        if(title==null || !video.matches("tt[0-9]+(:[0-9]+:[0-9]+)?")) { app.toast("Download unavailable."); return; }
        new AlertDialog.Builder(app).setTitle("Download "+caption+"?")
                .setMessage(size(folder.getUsableSpace())+" available. Keep Stremio open. Only save direct video files you have permission to download.")
                .setNegativeButton("Cancel",null).setPositiveButton("Download",(d,i) -> {
                    if(active!=null) return;
                    OfflineFile job=new OfflineFile();
                    active=job;
                    label=caption;
                    String name=UUID.randomUUID().toString()+".video";
                    File target=new File(folder,name);
                    app.toast("Downloading. Open My List › Downloads for progress.");
                    io.execute(() -> {
                        try {
                            JSONObject row=new JSONObject(title,new String[]{"id","name","type"}).put("video",video).put("caption",caption);
                            job.download(url,target);
                            if(job.cancelled) { target.delete(); return; }
                            prefs.edit().putString(PREFIX+name,row.toString()).apply();
                        } catch(Exception unavailable) { target.delete(); }
                        finally {
                            app.runOnUiThread(() -> {
                                active=null;
                                if(app.isDestroyed()) return;
                                app.toast(target.isFile()?"Download complete":job.cancelled?"Download cancelled":"Download unavailable. Check the source and free space.");
                                if(refresh!=null) refresh.run();
                            });
                        }
                    });
                }).show();
    }
    void show() {
        LinearLayout body=app.page("Downloads");
        LinearLayout list=app.stack(false);
        body.addView(list);
        refresh=() -> {
            if(!list.isAttachedToWindow()) return;
            list.removeAllViews();
            app.append(list,app.label(size(folder.getUsableSpace())+" available    ·    Saved on this TV",15,0xffbdbdc5,false));
            OfflineFile job=active;
            if(job!=null) {
                TextView status=app.label(label,16,-1,true);
                app.append(list,status);
                status.post(new Runnable() {
                    public void run() {
                        if(!status.isAttachedToWindow() || active!=job) return;
                        status.setText(label+"    ·    "+size(job.bytes)+" / "+size(job.total));
                        status.postDelayed(this,600);
                    }
                });
                app.append(list,app.action("Cancel download",this::cancel));
            }
            int count=0;
            for(String key:prefs.getAll().keySet()) {
                if(!key.startsWith(PREFIX)) continue;
                String name=key.substring(PREFIX.length());
                if(!name.matches("[0-9a-f-]{36}\\.video")) continue;
                File file=new File(folder,name);
                if(!file.isFile()) continue;
                try {
                    JSONObject item=new JSONObject(prefs.getString(key,""));
                    LinearLayout row=app.stack(true);
                    TextView play=app.action("Play    "+item.getString("caption")+"   ·   "+size(file.length()),() -> app.playOffline(item,file));
                    play.setMaxLines(2);
                    row.addView(play,new LinearLayout.LayoutParams(0,-2,1));
                    app.append(row,app.action("Delete",() -> new AlertDialog.Builder(app).setTitle("Delete this download?")
                            .setNegativeButton("Cancel",null).setPositiveButton("Delete",(d,i) -> {
                                if(file.delete()) {
                                    prefs.edit().remove(key).remove("offline/"+item.optString("video")).apply();
                                    refresh.run();
                                }
                            }).show()));
                    app.append(list,row);
                    count++;
                } catch(Exception ignored) {}
            }
            if(count==0 && job==null) app.append(list,app.label("Select Download next to a direct video source to save it here.",16,-1,false));
        };
        refresh.run();
    }
}
