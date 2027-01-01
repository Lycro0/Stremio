package net.lycro.stremio.tv;

import java.util.*;
import org.json.JSONObject;

/** History uses stable title identities even when late catalog pages shuffle the pool. */
final class HeroDeck {
    private final List<JSONObject> history=new ArrayList<>();
    private final Set<String> served;
    private int position=-1;
    HeroDeck(Set<String> served) { this.served=served; }
    int position() { return position; }
    JSONObject current() { return position<0?null:history.get(position); }
    boolean move(int step,List<JSONObject> pool,Set<String> known) {
        if(step<0) {
            if(position==0 || position<0) return false;
            position--;
            return true;
        }
        if(position+1<history.size()) { position++;return true; }
        for(JSONObject item:pool) {
            String id=Account.id(item);
            if(known.contains(id) || !served.add(id)) continue;
            history.add(item);
            position++;
            return true;
        }
        return false;
    }
}
