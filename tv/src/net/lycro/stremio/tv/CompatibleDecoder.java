package net.lycro.stremio.tv;

import android.content.Context;
import android.media.MediaFormat;
import android.os.Build;
import android.os.Handler;
import androidx.media3.common.*;
import androidx.media3.exoplayer.mediacodec.*;
import androidx.media3.exoplayer.video.*;
import java.util.List;

/** Keep display resolution, codec initialization data and HDR metadata on a base-layer retry. */
final class CompatibleDecoder extends MediaCodecVideoRenderer {
    private final FilmSurface.Timing timing;
    private final boolean fire;
    CompatibleDecoder(Context context,MediaCodecAdapter.Factory factory,MediaCodecSelector selector,
                      long joining,Handler handler,VideoRendererEventListener listener,FilmSurface.Timing timing) {
        super(context,factory,selector,joining,true,handler,listener,50);
        this.timing=timing;
        fire="Amazon".equalsIgnoreCase(Build.MANUFACTURER) || Build.MODEL.startsWith("AFT");
    }
    // Media3 1.5.1 returns no alternate MIME for dvhe.07. Change the format
    // before track capability checks or the player can silently select only audio.
    static Format decoderFormat(Format format,boolean fire,int mode) {
        if(format.drmInitData!=null || !MimeTypes.VIDEO_DOLBY_VISION.equals(format.sampleMimeType)
                || !VideoPolicy.baseLayer(format.codecs,fire,mode)) return format;
        return format.buildUpon().setSampleMimeType(MimeTypes.VIDEO_H265).setCodecs(null).build();
    }
    @Override protected int supportsFormat(MediaCodecSelector selector,Format format)
            throws MediaCodecUtil.DecoderQueryException {
        return super.supportsFormat(selector,decoderFormat(format,fire,timing.mode));
    }
    @Override protected List<MediaCodecInfo> getDecoderInfos(MediaCodecSelector selector,Format format,boolean secure)
            throws MediaCodecUtil.DecoderQueryException {
        return super.getDecoderInfos(selector,decoderFormat(format,fire,timing.mode),secure);
    }
    @Override protected MediaFormat getMediaFormat(Format format,String mime,CodecMaxValues max,float rate,
                                                   boolean noPostProcess,int session) {
        // Avoid passing a Dolby Vision profile number to a Main10 codec.
        if(MimeTypes.VIDEO_H265.equals(mime)) format=decoderFormat(format,fire,1);
        return super.getMediaFormat(format,mime,max,rate,noPostProcess,session);
    }
}
