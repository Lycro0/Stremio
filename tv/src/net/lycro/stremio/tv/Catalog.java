package net.lycro.stremio.tv;

import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.net.Uri;
import org.json.JSONArray;
import org.json.JSONObject;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.URI;
import java.text.SimpleDateFormat;
import java.util.Date;
import java.util.Locale;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import javax.net.ssl.HttpsURLConnection;

final class Catalog {
    static final String BASE = "https://v3-cinemeta.strem.io";

    static boolean https(String value) {
        Uri u = Uri.parse(value);
        return "https".equals(u.getScheme()) && u.getHost() != null && u.getUserInfo() == null;
    }

    private static byte[] read(String address, int limit) throws IOException {
        if (!https(address)) throw new IOException("HTTPS required");
        HttpsURLConnection c = (HttpsURLConnection)URI.create(address).toURL().openConnection();
        c.setConnectTimeout(6500);
        c.setReadTimeout(8500);
        try {
            if (c.getResponseCode() != 200 || c.getContentLength() > limit) throw new IOException("Request failed");
            try (InputStream stream = c.getInputStream()) {
                byte[] buffer = new byte[16384];
                ByteArrayOutputStream bytes = new ByteArrayOutputStream();
                int n;
                while ((n = stream.read(buffer)) != -1) {
                    if (Thread.currentThread().isInterrupted() || bytes.size() + n > limit)
                        throw new IOException("Cancelled or too large");
                    bytes.write(buffer, 0, n);
                }
                return bytes.toByteArray();
            }
        } finally { c.disconnect(); }
    }

    static JSONObject json(String url) throws Exception {
        return new JSONObject(new String(read(url, 5 * 1024 * 1024), "UTF-8"));
    }

    static Bitmap image(String address, int width) throws Exception {
        byte[] bytes = read(address, 5 * 1024 * 1024);
        BitmapFactory.Options options = new BitmapFactory.Options();
        options.inJustDecodeBounds = true;
        BitmapFactory.decodeByteArray(bytes, 0, bytes.length, options);
        if (options.outWidth < 1 || options.outHeight < 1 ||
            (long)options.outWidth * options.outHeight > 32000000) return null;
        options.inSampleSize = 1;
        while (options.outWidth / options.inSampleSize >= width * 2 ||
               options.outHeight / options.inSampleSize > 1600) options.inSampleSize *= 2;
        options.inJustDecodeBounds = false;
        return BitmapFactory.decodeByteArray(bytes, 0, bytes.length, options);
    }

    static String date(JSONObject data) {
        String raw = data.optString("released");
        if (raw.length() >= 10) {
            SimpleDateFormat iso = new SimpleDateFormat("yyyy-MM-dd", Locale.US);
            iso.setLenient(false);
            try {
                Date day = iso.parse(raw.substring(0,10));
                return new SimpleDateFormat("MMMM d, yyyy", Locale.getDefault()).format(day);
            } catch (Exception ignored) {}
        }
        return data.optString("releaseInfo", data.optString("year"));
    }

    static String base(String manifest) {
        return manifest.substring(0, manifest.length() - "/manifest.json".length());
    }

    static String text(JSONObject obj, String key) {
        return obj.isNull(key) ? "" : obj.optString(key);
    }

    static String titles(JSONObject meta, String key) {
        JSONArray values = meta.optJSONArray(key);
        if (values == null) return text(meta, key);
        StringBuilder result = new StringBuilder();
        for (int i = 0; i < Math.min(4, values.length()); i++) {
            if (i > 0) result.append("   ·   ");
            result.append(values.optString(i));
        }
        return result.toString();
    }

    private static String slug(String name) {
        return name.toLowerCase(Locale.US).replaceAll("['’]", "").replaceAll("[^a-z0-9]+", "_").replaceAll("^_|_$", "");
    }

    // Same title, kind, year and publisher checks used by the desktop trailer index.
    static String trailer(JSONObject meta) throws Exception {
        String name = slug(meta.optString("name"));
        String year = meta.optString("releaseInfo", meta.optString("year"));
        if (year.length() < 4 || name.isEmpty() || name.length() > 128) return "";
        year = year.substring(0,4);
        if (!year.matches("[0-9]{4}")) return "";
        boolean series = "series".equals(meta.optString("type"));
        String root = "https://www.rottentomatoes.com/" + (series ? "tv/" : "m/");
        for (String path : new String[]{name, name + "_" + year}) {
            String html;
            try { html = new String(read(root + path, 3500000), "UTF-8"); }
            catch (IOException unavailable) { continue; }
            Matcher script = Pattern.compile("application/ld\\+json\">([\\s\\S]*?)</script>").matcher(html);
            if (!script.find()) continue;
            JSONObject data = new JSONObject(script.group(1));
            String title = slug(data.optString("name"));
            String canonical = data.optString("url");
            JSONObject video = data.optJSONObject("video");
            if (!canonical.startsWith(root) || (!title.equals(name) && !title.equals(name + "_" + year))
                || !data.optString("@type").equals(series ? "TVSeries" : "Movie")
                || !data.optString("dateCreated").startsWith(year) || video == null
                || !"MPX".equals(video.optString("sourceOrganization"))) continue;
            String label = video.optString("name").toLowerCase(Locale.US);
            String source = video.optString("contentUrl");
            String prefix = canonical + "/videos/";
            if (!label.contains("trailer") || label.contains("red band") || !source.startsWith(prefix)) continue;
            String id = source.substring(prefix.length());
            if (id.matches("[A-Za-z0-9_-]{6,24}"))
                return "https://link.theplatform.com/s/NGweTC/media/" + id + "?formats=M3U+none";
        }
        return "";
    }
}
