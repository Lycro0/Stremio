package net.lycro.stremio.tv;

import org.json.JSONArray;
import org.json.JSONObject;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;

/** Segment times, player positions and Stremio resume offsets are in milliseconds. */
final class TVPlayback {
    static int target(int current,int duration,int seconds) {
        if (duration<=0) return Math.max(0,current);
        return (int)Math.max(0,Math.min(duration-1L,current+1000L*seconds));
    }
    static int progress(int current,int duration) {
        return duration<=0?0:(int)Math.min(10000L,Math.max(0L,current*10000L/duration));
    }
    static String time(int milliseconds) {
        int seconds=Math.max(0,milliseconds)/1000;
        return seconds>=3600?String.format(Locale.US,"%d:%02d:%02d",seconds/3600,seconds/60%60,seconds%60)
                :String.format(Locale.US,"%d:%02d",seconds/60,seconds%60);
    }
    static final class Segment {
        final String name;
        final int start, end;
        Segment(String name,int start,int end) { this.name=name; this.start=start; this.end=end; }
        boolean contains(int position) { return position>=start && position<end; }
        boolean opening() { return name.equals("intro") || name.equals("recap"); }
    }

    static String lookup(String id,int duration) {
        if (id==null || !id.matches("tt[0-9]+(:[0-9]+:[0-9]+)?") || duration<=0) return null;
        String[] parts=id.split(":");
        return "https://api.theintrodb.org/v3/media?duration_ms="+(duration/1000*1000)+"&imdb_id="+parts[0]
                +(parts.length==3?"&season="+parts[1]+"&episode="+parts[2]:"");
    }

    static List<Segment> segments(JSONObject result,int duration) {
        List<Segment> items=new ArrayList<>();
        for (String name:new String[]{"intro","recap","credits","preview"}) {
            JSONArray list=result.optJSONArray(name);
            for (int i=0;list!=null && i<Math.min(list.length(),32);i++) {
                JSONObject row=list.optJSONObject(i);
                if (row==null || (row.isNull("start_ms") && row.isNull("end_ms"))) continue;
                int start=row.optInt("start_ms",0);
                int end=row.optInt("end_ms",name.equals("credits")?duration:-1);
                if (start>=0 && end>start && end<=duration && end-start<duration/2)
                    items.add(new Segment(name,start,end));
            }
        }
        return items;
    }

    static String captionKind(String label,boolean forced,boolean cc,boolean sdh) {
        String words=" "+label.toLowerCase(Locale.ROOT).replaceAll("[^a-z0-9]+"," ")+" ";
        if(forced || words.contains(" forced ")) return "Forced";
        if(sdh || words.contains(" sdh ") || words.contains(" hearing impaired ")) return "SDH";
        if(cc || words.contains(" cc ") || words.contains(" closed captions ")) return "CC";
        return "Subtitles";
    }
    static String audioLanguage(String tag,String label) {
        String normalized=language(tag);
        if(!normalized.isEmpty() && !normalized.equals("mul") && !normalized.equals("zxx")) return normalized;
        // Some MKVs label their tracks "Japanese 5.1" but set the language to und.
        if(label==null || label.contains("://")) return "";
        for(String word:label.toLowerCase(Locale.ROOT).split("[^a-z]+")) {
            if(word.length()<3) continue;
            String code=Languages.aliases.get(word);
            if(code!=null) return code;
        }
        return "";
    }
    static String languageName(String code) {
        if(code.isEmpty()) return "Unknown language";
        String name=Locale.forLanguageTag(code).getDisplayLanguage(Locale.ENGLISH);
        return name.isEmpty()?code:name;
    }
    static String language(String input) {
        if(input==null) return "";
        String value=input.toLowerCase(Locale.US).split("[,;/_-]",2)[0].trim();
        if (value.isEmpty() || value.equals("und")) return "";
        if(value.length()==2) return value;
        switch(value) {
            case "pob": return "pt";
            case "fre": return "fr";
            case "ger": return "de";
            case "dut": return "nl";
            case "chi": return "zh";
            case "cze": return "cs";
            case "gre": return "el";
            case "rum": return "ro";
        }
        String match=Languages.aliases.get(value);
        return match==null?value:match;
    }
    // A single provider can supply hundreds of tracks for the same language.
    private static final class Languages {
        static final java.util.Map<String,String> aliases=new java.util.HashMap<>();
        static {
            for(String code:Locale.getISOLanguages()) {
                Locale locale=Locale.forLanguageTag(code);
                aliases.put(locale.getDisplayLanguage(Locale.ENGLISH).toLowerCase(Locale.US),code);
                try { aliases.put(locale.getISO3Language(),code); }
                catch(java.util.MissingResourceException ignored) {}
            }
        }
    }
}
