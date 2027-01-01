package net.lycro.stremio.tv;

import org.json.JSONArray;
import org.json.JSONObject;
import java.io.*;
import java.net.URI;
import java.text.SimpleDateFormat;
import java.util.*;
import javax.net.ssl.HttpsURLConnection;

/** Stremio account transport. Auth keys only go to the fixed API host.
 * Add-on requests use the original transport including its configured path. */
final class Account {
    static final class Expired extends IOException { private static final long serialVersionUID = 1L; }
    private static Object call(String command, JSONObject body) throws Exception {
        HttpsURLConnection c = (HttpsURLConnection) URI.create("https://api.strem.io/api/" + command).toURL().openConnection();
        c.setInstanceFollowRedirects(false);
        c.setUseCaches(false);
        c.setConnectTimeout(8000);
        c.setReadTimeout(15000);
        c.setRequestMethod("POST");
        c.setDoOutput(true);
        c.setRequestProperty("Content-Type","application/json");
        try {
            byte[] bytes = body.toString().getBytes("UTF-8");
            c.setFixedLengthStreamingMode(bytes.length);
            try (OutputStream out = c.getOutputStream()) { out.write(bytes); }
            int status = c.getResponseCode();
            if (status != 200) throw new IOException();
            ByteArrayOutputStream result = new ByteArrayOutputStream();
            try (InputStream in = c.getInputStream()) {
                byte[] chunk = new byte[8192];
                for (int n; (n = in.read(chunk)) != -1;) {
                    if (result.size()+n > 12*1024*1024) throw new IOException();
                    result.write(chunk,0,n);
                }
            }
            JSONObject response = new JSONObject(result.toString("UTF-8"));
            if (!response.isNull("error")) {
                JSONObject e = response.optJSONObject("error");
                if (e != null && e.optInt("code")==1) throw new Expired();
                throw new IOException();
            }
            return response.get("result");
        } finally { c.disconnect(); }
    }

    static String login(String email, String password) throws Exception {
        JSONObject user = (JSONObject)call("login",new JSONObject().put("type","Login")
                .put("email",email).put("password",password).put("facebook",false));
        if (user.isNull("authKey") || user.getString("authKey").isEmpty()) throw new IOException();
        return user.getString("authKey");
    }
    static void logout(String key) {
        try { call("logout",new JSONObject().put("authKey",key).put("type","Logout")); }
        catch (Exception ignored) { /* Local credentials are cleared even offline. */ }
    }
    static JSONArray addons(String key) throws Exception {
        JSONObject result = (JSONObject)call("addonCollectionGet",new JSONObject().put("type","AddonCollectionGet")
                .put("authKey",key).put("update",true));
        return result.getJSONArray("addons");
    }
    static JSONArray library(String key, String id) throws Exception {
        JSONArray ids = new JSONArray();
        if (id!=null) ids.put(id);
        return (JSONArray)call("datastoreGet",new JSONObject().put("authKey",key)
                .put("collection","libraryItem").put("ids",ids).put("all",id==null));
    }

    static String id(JSONObject item) { return item.optString("_id",item.optString("id")); }
    static JSONObject mutation(JSONObject title, JSONObject old, Boolean saved, String video, int offset, int duration, String now) throws Exception {
        String id = id(title);
        if (id.isEmpty() || (old!=null && (!id.equals(id(old)) || !title.getString("type").equals(old.getString("type"))))) throw new IOException();
        JSONObject item = old == null ? new JSONObject(title,new String[]{"type","name","poster"})
                .put("_id",id).put("_ctime",now).put("posterShape","poster").put("behaviorHints",new JSONObject())
                .put("removed",true).put("temp",true) : new JSONObject(old.toString());
        JSONObject state = old == null ? new JSONObject().put("timesWatched",0).put("timeWatched",0)
                .put("overallTimeWatched",0).put("timeOffset",0).put("duration",0).put("flaggedWatched",0)
                .put("watched",JSONObject.NULL).put("lastWatched",JSONObject.NULL).put("noNotif",false) : item.getJSONObject("state");
        if (saved!=null) {
            if (!saved && old==null) throw new IOException();
            item.put("removed",!saved).put("temp",false);
        } else {
            if (video==null || !(video.equals(id) || video.startsWith(id+":")) || duration<=0 || offset<0 || offset>duration) throw new IOException();
            if (!state.isNull("lastWatched") && state.optString("lastWatched").compareTo(now)>0) throw new IOException();
            if (!video.equals(state.optString("video_id"))) state.put("timeWatched",0).put("flaggedWatched",0);
            state.put("video_id",video).put("timeOffset",offset).put("duration",duration).put("lastWatched",now);
        }
        return item.put("state",state).put("_mtime",now);
    }
    static String stamp() {
        SimpleDateFormat f = new SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'",Locale.US);
        f.setTimeZone(TimeZone.getTimeZone("UTC"));
        return f.format(new Date());
    }
    static JSONObject update(String key, JSONObject title, Boolean save, String video, int position, int duration, String stamp) throws Exception {
        JSONArray rows = library(key,id(title));
        if (rows.length()>1) throw new IOException();
        JSONObject merged = mutation(title,rows.length()==0 ? null : rows.getJSONObject(0),save,video,position,duration,stamp);
        call("datastorePut",new JSONObject().put("authKey",key).put("collection","libraryItem")
                .put("changes",new JSONArray().put(merged)));
        return merged;
    }

    static String endpoint(String manifest, String resource) {
        try {
            URI uri = URI.create(manifest);
            if (!"https".equals(uri.getScheme()) || uri.getHost()==null || uri.getUserInfo()!=null ||
                uri.getFragment()!=null || !uri.getRawPath().endsWith("/manifest.json")) return null;
            String path = uri.getRawPath();
            return "https://"+uri.getRawAuthority()+path.substring(0,path.length()-"manifest.json".length())
                    +resource+".json"+(uri.getRawQuery()==null ? "" : "?"+uri.getRawQuery());
        } catch (Exception bad) { return null; }
    }
    private static boolean matches(JSONArray values, String value, boolean prefix) {
        if (values==null || values.length()==0) return prefix;
        for (int i=0;i<values.length();i++) {
            String candidate = values.optString(i);
            if (!candidate.isEmpty() && (prefix ? value.startsWith(candidate) : value.equals(candidate))) return true;
        }
        return false;
    }
    static boolean streams(JSONObject manifest, String type, String id) {
        return supports(manifest,"stream",type,id);
    }
    static boolean supports(JSONObject manifest,String resource,String type,String id) {
        JSONArray rules = manifest.optJSONArray("resources");
        if (rules==null) return false;
        for (int i=0;i<rules.length();i++) {
            JSONObject rule = rules.optJSONObject(i);
            if (rule==null && resource.equals(rules.optString(i))) rule = manifest;
            else if (rule==null || !resource.equals(rule.optString("name"))) continue;
            JSONArray types = rule.optJSONArray("types");
            if (matches(types==null ? manifest.optJSONArray("types") : types,type,false)
                    && matches(rule.optJSONArray("idPrefixes"),id,true)) return true;
        }
        return false;
    }
}
