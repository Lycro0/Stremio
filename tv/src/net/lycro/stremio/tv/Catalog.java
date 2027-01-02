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

    static byte[] read(String address, int limit) throws IOException {
        return read(address,limit,true);
    }
    private static byte[] read(String address,int limit,boolean follow) throws IOException {
        if (!https(address)) throw new IOException("HTTPS required");
        HttpsURLConnection c = (HttpsURLConnection)URI.create(address).toURL().openConnection();
        c.setInstanceFollowRedirects(follow);
        c.setUseCaches(false);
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

    static String ratingResponse(String url) throws Exception {
        return new String(read(url,1000000,false),"UTF-8");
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
    // Android's native player probes the URL suffix before following redirects.
    // Give it one compatible muxed HLS playlist, not a redirector or a set of
    // alternate audio/subtitle tracks that small devices cannot always probe.
    static String playlist(URI base,String manifest) {
        return playlist(base,manifest,1080);
    }
    static String playlist(URI base,String manifest,int maxHeight) {
        String host=base.getHost();
        if (!"https".equals(base.getScheme()) || host==null || base.getUserInfo()!=null ||
                !(host.endsWith(".akamaized.net") || host.endsWith(".fandango.com"))) return "";
        String[] lines=manifest.split("\\r?\\n");
        Pattern size=Pattern.compile("RESOLUTION=[0-9]+x([0-9]{2,4})");
        Pattern bandwidth=Pattern.compile("[:,] *BANDWIDTH=([0-9]{1,10})");
        String best="";
        int height=0;
        long rate=0;
        for (int i=0;i+1<lines.length;i++) {
            String line=lines[i];
            if (!line.startsWith("#EXT-X-STREAM-INF:") || line.contains("AUDIO=") || !line.contains("avc1")) continue;
            Matcher m=size.matcher(line);
            if (!m.find()) continue;
            int h=Integer.parseInt(m.group(1));
            Matcher bitrate=bandwidth.matcher(line);
            long bits=bitrate.find()?Long.parseLong(bitrate.group(1)):0;
            if(h<=0 || h>maxHeight || h<height || (h==height && bits<=rate)) continue;
            URI media;
            try { media=base.resolve(lines[i+1].trim()); }
            catch(IllegalArgumentException malformed) { continue; }
            if ("https".equals(media.getScheme()) && base.getRawAuthority().equals(media.getRawAuthority())
                    && media.getPath()!=null && media.getPath().endsWith(".m3u8")) {
                best=media.toString();
                height=h;
                rate=bits;
            }
        }
        return best;
    }
    static String resolve(String url,Review review) {
        if (!url.startsWith("https://link.theplatform.com/s/NGweTC/media/")) return "";
        try {
            HttpsURLConnection c=(HttpsURLConnection)URI.create(url).toURL().openConnection();
            c.setConnectTimeout(4000);
            c.setReadTimeout(5000);
            try {
                if (c.getResponseCode()!=200) return "";
                try (InputStream in=c.getInputStream()) {
                    ByteArrayOutputStream data=new ByteArrayOutputStream();
                    byte[] buf=new byte[8192];
                    for(int n;(n=in.read(buf))!=-1;) {
                        if (data.size()+n>65536) return "";
                        data.write(buf,0,n);
                    }
                    URI base=c.getURL().toURI();
                    String manifest=data.toString("UTF-8");
                    String best=playlist(base,manifest);
                    String backup=playlist(base,manifest,720);
                    if(backup.equals(best)) backup=playlist(base,manifest,540);
                    if(!backup.equals(best)) review.fallback=backup;
                    return best;
                }
            } finally { c.disconnect(); }
        } catch (Exception ignored) { return ""; }
    }

    static final class Review {
        long expiry;
        String page="", trailer="", fallback="", critics="", audience="";
    }
    private static final class Reviews {
        static final android.util.LruCache<String,Review> cache = new android.util.LruCache<>(80);
    }
    static String[] identity(JSONObject meta) {
        String name=slug(meta.optString("name"));
        String id=meta.optString("id");
        boolean series="series".equals(meta.optString("type")) || "anime".equals(meta.optString("type"));
        String year="";
        for(String key:new String[]{"releaseInfo","year","released"}) {
            String value=meta.optString(key);
            if(value.length()>=4 && value.substring(0,4).matches("[0-9]{4}")) {
                year=value.substring(0,4);
                break;
            }
        }
        if(series && ("tt12343534".equals(id) || ("jujutsu_kaisen_tv".equals(name) && "2020".equals(year))))
            return new String[]{"jujutsu_kaisen","2020"};
        if(!series && ("tt14331144".equals(id) || (name.matches("jujutsu_kaisen_0(_the_movie)?") && year.matches("202[12]"))))
            return new String[]{"jujutsu_kaisen_0_the_movie","2022"};
        return new String[]{name,year};
    }

    private static JSONObject structured(String html) throws Exception {
        String marker="application/ld+json\">";
        int start=html.indexOf(marker);
        if(start<0) return null;
        int end=html.indexOf("</script>",start);
        return end<0?null:new JSONObject(html.substring(start+marker.length(),end));
    }

    static String trailerId(JSONObject data,String html,String name,boolean series) {
        String prefix=data.optString("url")+"/videos/";
        JSONObject video=data.optJSONObject("video");
        String primary="";
        if(video!=null && "MPX".equals(video.optString("sourceOrganization"))) {
            String label=video.optString("name").toLowerCase(Locale.US);
            String source=video.optString("contentUrl");
            if(label.contains("trailer") && !label.contains("red band") && source.startsWith(prefix)
                    && source.substring(prefix.length()).matches("[A-Za-z0-9_-]{6,24}"))
                primary=source.substring(prefix.length());
        }
        if(!series && !primary.isEmpty()) return primary;
        int start=html.indexOf("data-qa=\"videos-carousel\"");
        int end=html.indexOf("</carousel-slider>",start);
        if(start>=0 && end>start) {
            for(String tile:html.substring(start,end).split("<tile-video")) {
                int close=tile.indexOf("</tile-video>");
                if(close<0) continue;
                String content=tile.substring(0,close);
                Matcher caption=Pattern.compile("alt=\"([^\"]+): (Series Trailer|Season 1 Trailer|Official Trailer|Trailer( [1-3])?)\"",Pattern.CASE_INSENSITIVE).matcher(content);
                Matcher token=Pattern.compile("data-public-id=\"([A-Za-z0-9_-]{6,24})\"").matcher(content);
                if(caption.find() && slug(caption.group(1)).equals(name) && token.find()
                        && Pattern.compile("data-mpx-id=\"[0-9]+\"").matcher(content).find()) return token.group(1);
            }
        }
        return primary;
    }

    static String seasonTrailer(String html,String parent,String name,String year) throws Exception {
        JSONObject data=structured(html);
        if(data==null || !"TVSeason".equals(data.optString("@type")) || !(parent+"/s01").equals(data.optString("url"))) return "";
        JSONObject show=data.optJSONObject("partOfSeries");
        if(show==null || !"TVSeries".equals(show.optString("@type")) || !parent.equals(show.optString("url"))
                || !name.equals(slug(show.optString("name"))) || !show.optString("startDate").startsWith(year)) return "";
        return trailerId(data,html,name,true);
    }

    static Review review(JSONObject meta) throws Exception {
        String key=meta.optString("type")+"/"+meta.optString("id");
        Review hit=Reviews.cache.get(key);
        if(hit!=null && android.os.SystemClock.elapsedRealtime()<hit.expiry) return hit;
        boolean series="series".equals(meta.optString("type")) || "anime".equals(meta.optString("type"));
        String[] identity=identity(meta);
        Review result=lookup(identity[0],identity[1],series);
        String imdb=meta.optString("id");
        if(result.trailer.isEmpty() && imdb.matches("tt[0-9]{7,10}")) {
            String kind=series?"series":"movie";
            try {
                JSONObject official=json(BASE+"/meta/"+kind+"/"+imdb+".json").getJSONObject("meta");
                if(imdb.equals(official.optString("id")) && kind.equals(official.optString("type"))) {
                    String[] alt=identity(official);
                    if(!java.util.Arrays.equals(identity,alt)) {
                        Review candidate=lookup(alt[0],alt[1],series);
                        if(!candidate.trailer.isEmpty()) result=candidate;
                    }
                }
            } catch(Exception ignored) {}
        }
        result.expiry=android.os.SystemClock.elapsedRealtime()+(result.trailer.isEmpty()?90000:180000);
        if(!imdb.isEmpty()) Reviews.cache.put(key,result);
        return result;
    }

    private static Review lookup(String name,String year,boolean series) throws Exception {
        Review result=new Review();
        if(year.length()!=4 || name.isEmpty() || name.length()>128) return result;
        String root = "https://www.rottentomatoes.com/" + (series ? "tv/" : "m/");
        for (String path : new String[]{name, name + "_" + year}) {
            String html;
            try { html = new String(read(root + path, 3500000), "UTF-8"); }
            catch (IOException unavailable) { continue; }
            JSONObject data=structured(html);
            if(data==null) continue;
            String title = slug(data.optString("name"));
            String canonical = data.optString("url");
            if (!canonical.startsWith(root) || (!title.equals(name) && !title.equals(name + "_" + year))
                || !data.optString("@type").equals(series ? "TVSeries" : "Movie")
                || !data.optString("dateCreated").startsWith(year)) continue;
            result.page=canonical;
            JSONObject score=data.optJSONObject("aggregateRating");
            int critics=score==null?-1:score.optInt("ratingValue",-1);
            if (critics>=0 && critics<=100) result.critics=critics+"%";
            Matcher fans=Pattern.compile("\"audienceScore\"\\s*:\\s*\\{[^}]*?\"scorePercent\":\"(100|[0-9]{1,2})%\"").matcher(html);
            if (fans.find()) result.audience=fans.group(1)+"%";
            String id=trailerId(data,html,name,series);
            if(series && id.isEmpty() && canonical.equals(root+path)) {
                try {
                    String season=new String(read(canonical+"/s01",3500000),"UTF-8");
                    id=seasonTrailer(season,canonical,name,year);
                } catch(Exception ignored) {}
            }
            if(!id.isEmpty()) result.trailer=resolve("https://link.theplatform.com/s/NGweTC/media/"+id+"?formats=M3U+none",result);
            return result;
        }
        return result;
    }
}
