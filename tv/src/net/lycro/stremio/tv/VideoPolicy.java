package net.lycro.stremio.tv;

import java.util.Locale;

/** Only backward-compatible Dolby Vision profiles may be sent to a plain HEVC decoder. */
final class VideoPolicy {
    static final String[] MODES={"Automatic","Prefer HEVC base layer","Use device decoder order"};
    static boolean baseLayer(String codecs,boolean fire,int mode) {
        if(codecs==null || mode==2) return false;
        String c=codecs.toLowerCase(Locale.ROOT);
        if(!c.startsWith("dvhe.") && !c.startsWith("dvh1.")) return false;
        return (c.startsWith("dvhe.07.") || c.startsWith("dvh1.07.")) && (mode==1 || fire)
                || (c.startsWith("dvhe.08.") || c.startsWith("dvh1.08.")) && mode==1;
    }
    static boolean missingFrame(int start,int now,boolean rendered,boolean videoTrack) {
        return videoTrack && !rendered && now-start>=4500;
    }
}
