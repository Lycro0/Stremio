package net.lycro.stremio.tv;

import java.util.*;
import org.json.*;
import java.util.regex.*;

final class TitleScores {
    private static final Pattern NUMBER=Pattern.compile("([0-9]{1,3}(?:\\.[0-9]{1,3})?)(%|/10|/100|/5|/4)?");
    private final Map<String,String> values=new LinkedHashMap<>();
    private void add(String source,String raw) {
        String name=source.toLowerCase(Locale.ROOT).replaceAll("[^a-z]","");
        int scale;
        switch (name) {
            case "trakt": case "tmdb": case "myanimelist": scale=10; break;
            case "metascore": name="metacritic"; scale=100; break;
            case "metacritic": scale=100; break;
            case "letterboxd": scale=5; break;
            case "rogerebert": name="ebert"; scale=4; break;
            case "ebert": scale=4; break;
            default: return;
        }
        Matcher m=NUMBER.matcher(raw.trim());
        if (!m.matches()) return;
        double n=Double.parseDouble(m.group(1));
        String unit=m.group(2);
        if ("%".equals(unit)) scale=100;
        else if (unit!=null) scale=Integer.parseInt(unit.substring(1));
        if (n<=0 || n>scale || values.containsKey(name)) return;
        values.put(name,m.group(1)+(scale==100 && !name.equals("metacritic")?"%":"/"+scale));
    }
    static Map<String,String> parse(JSONObject raw,String id,String type,String provider) {
        TitleScores out=new TitleScores();
        boolean mdb=provider.equals("mdb");
        if (mdb) {
            JSONObject ids=raw.optJSONObject("ids");
            if (ids==null || !id.equals(ids.optString("imdb"))
                    || !(type.equals("series")?"show":"movie").equals(raw.optString("type"))) return out.values;
        } else {
            if (provider.equals("omdb") && (!id.equals(raw.optString("imdbID")) || !type.equals(raw.optString("Type"))
                    || !raw.optString("Response").equals("True"))) return out.values;
            if (provider.equals("addon") && (!id.equals(raw.optString("id")) || !type.equals(raw.optString("type")))) return out.values;
            out.add("tmdb",raw.optString("tmdbRating"));
            out.add("metacritic",raw.optString("Metascore",raw.optString("metascore")));
        }
        for(String key:new String[]{"ratings","Ratings"}) {
            JSONObject obj=raw.optJSONObject(key);
            if (obj!=null && !mdb) {
                Iterator<String> names=obj.keys();
                for (int i=0;i<48 && names.hasNext();i++) {
                    String name=names.next();
                    out.add(name,obj.optString(name));
                }
            }
            JSONArray list=raw.optJSONArray(key);
            for(int i=0; list!=null && i<Math.min(48,list.length());i++) {
                JSONObject entry=list.optJSONObject(i);
                if (entry==null) continue;
                String source=entry.optString("source",entry.optString("Source")).toLowerCase(Locale.ROOT);
                String value=entry.optString("value",entry.optString("Value"));
                if (mdb && !source.matches("metacritic|rogerebert|ebert")) {
                    if (entry.isNull("value")) continue;
                    value=entry.optString("score")+"%";
                }
                out.add(source,value);
            }
        }
        return out.values;
    }
    static String tmdb(String html) {
        Matcher m=Pattern.compile("data-percent=\"([0-9]{1,3}(?:\\.[0-9]+)?)\"").matcher(html);
        if (!m.find()) return "";
        double value=Double.parseDouble(m.group(1));
        return value>=1 && value<=100?Math.round(value)+"%":"";
    }
}
