package net.lycro.stremio.tv;

import org.json.JSONArray;
import org.json.JSONObject;
import java.util.*;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** Catalog selection and remote search without UI or network dependencies. */
final class Browsing {
    // Catalog order varies. Prefer regular episodes over specials and trailers.
    static String startEpisode(JSONArray videos,String resume) {
        String first="";
        int bestSeason=Integer.MAX_VALUE,bestNumber=Integer.MAX_VALUE;
        for(int i=0;videos!=null && i<videos.length();i++) {
            JSONObject ep=videos.optJSONObject(i);
            if(ep==null || ep.isNull("id")) continue;
            String id=ep.optString("id");
            if(id.isEmpty()) continue;
            if(id.equals(resume)) return id;
            int season=ep.optInt("season",-1),number=ep.optInt("episode",ep.optInt("number",-1));
            if(season<0 || number<0) continue;
            if(season==0 || number==0) season=Integer.MAX_VALUE;
            if(first.isEmpty() || season<bestSeason || (season==bestSeason && number<bestNumber)) {
                first=id;
                bestSeason=season;
                bestNumber=number;
            }
        }
        return first.isEmpty()?resume:first;
    }
    static int shift(int start,int length,int extent,int margin) {
        if(extent<=0 || length<=0) return 0;
        int gap=Math.min(margin,Math.max(0,(extent-length)/2));
        if(start<gap || length>=extent) return start-gap;
        return Math.max(0,start+length+gap-extent);
    }
    static boolean prefetch(int bottom,int height,int row) {
        return bottom+3*row>=height;
    }
    private static final Pattern EPISODE=Pattern.compile("(?i)^(?:s0*(\\d+)\\s*)?e?0*(\\d+)$");
    static boolean matchesEpisode(JSONObject item,String term) {
        String q=term.trim().toLowerCase(Locale.ROOT);
        Matcher m=EPISODE.matcher(q);
        if (m.matches()) {
            int number=item.optInt("episode",item.optInt("number",-1));
            return (m.group(1)==null || Integer.toString(item.optInt("season",-1)).equals(m.group(1)))
                    && Integer.toString(number).equals(m.group(2));
        }
        return item.optString("title",item.optString("name")).toLowerCase(Locale.ROOT).contains(q)
                || item.optString("released").startsWith(q);
    }
    static List<JSONObject> selection(Collection<JSONObject> all,String type,boolean alphabetical) {
        List<JSONObject> result=new ArrayList<>();
        for (JSONObject item:all) {
            if (item.optBoolean("removed") || !(type.isEmpty() || type.equals(item.optString("type")))) continue;
            result.add(item);
        }
        if (alphabetical) Collections.sort(result,(a,b) -> a.optString("name").compareToIgnoreCase(b.optString("name")));
        else Collections.sort(result,(a,b) -> b.optString("_mtime").compareTo(a.optString("_mtime")));
        return result;
    }
    static int add(List<JSONObject> pool,JSONArray items,int current,Random random) {
        Set<String> seen=new HashSet<>();
        for (JSONObject item:pool) seen.add(item.optString("id"));
        for (int i=0;i<items.length();i++) {
            JSONObject item=items.optJSONObject(i);
            if (item==null || !item.optString("id").matches("tt[0-9]+")
                    || !item.optString("background").startsWith("https://")
                    || !item.optString("type").matches("movie|series") || !seen.add(item.optString("id"))) continue;
            int slot=random.nextInt(pool.size()+1);
            pool.add(slot,item);
            if (slot<=current) current++;
        }
        return current;
    }
    private static final Pattern CACHED=Pattern.compile("(?i)\\b(?:rd|ad|pm|tb|dl|ed|oc)\\+|\\bcached\\b|⚡");
    private static int score(JSONObject item) {
        String title=(item.optString("name")+" "+item.optString("title",item.optString("description"))).toLowerCase(Locale.US);
        boolean cached=CACHED.matcher(title).find() && !title.contains("not cached") && !title.contains("uncached");
        return (cached?100:0) + (title.contains("2160")||title.contains("4k")?4:title.contains("1080")?3:title.contains("720")?2:0);
    }
    static List<JSONObject> ranked(JSONArray streams,boolean sort) {
        List<JSONObject> list=new ArrayList<>();
        Set<String> seen=new HashSet<>();
        for(int i=0;i<streams.length() && list.size()<500;i++) {
            JSONObject item=streams.optJSONObject(i);
            if (item==null) continue;
            String url=item.optString("url");
            if (url.startsWith("https://") && seen.add(url)) list.add(item);
        }
        if (sort) Collections.sort(list,(a,b) -> score(b)-score(a));
        return list;
    }
}
