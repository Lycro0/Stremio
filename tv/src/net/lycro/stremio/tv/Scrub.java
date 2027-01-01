package net.lycro.stremio.tv;

/** A held key owns a preview position until release. No decoder dependency. */
final class Scrub {
    private int direction;
    private int preview=-1;
    private long began,last;
    boolean active() { return preview>=0; }
    int value() { return preview; }
    static int step(long held) { return held<650?10:held<1500?30:held<2750?60:120; }
    void move(int sign,long now,int position,int duration) {
        if(duration<=0) return;
        if(!active() || direction!=sign) {
            if(!active()) preview=position;
            began=now;
            direction=sign;
        } else if(now-last<165) return;
        last=now;
        preview=TVPlayback.target(preview,duration,sign*step(now-began));
    }
    void point(float fraction,int duration) {
        if(duration>0) preview=(int)Math.min(duration-1L,Math.round(Math.max(0,Math.min(1,fraction))*(double)duration));
    }
    int finish() {
        int target=preview;
        preview=-1;
        direction=0;
        return target;
    }
}
