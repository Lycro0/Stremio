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
    @Override protected List<MediaCodecInfo> getDecoderInfos(MediaCodecSelector selector,Format format,boolean secure)
            throws MediaCodecUtil.DecoderQueryException {
        if(MimeTypes.VIDEO_DOLBY_VISION.equals(format.sampleMimeType)
                && VideoPolicy.baseLayer(format.codecs,fire,timing.mode)
                && MimeTypes.VIDEO_H265.equals(MediaCodecUtil.getAlternativeCodecMimeType(format))) {
            List<MediaCodecInfo> hevc=selector.getDecoderInfos(MimeTypes.VIDEO_H265,secure,false);
            if(!hevc.isEmpty()) return hevc;
        }
        return super.getDecoderInfos(selector,format,secure);
    }
    @Override protected MediaFormat getMediaFormat(Format format,String mime,CodecMaxValues max,float rate,
                                                   boolean noPostProcess,int session) {
        // Media3 would otherwise pass a Dolby Vision profile number to a Main10 codec.
        if(MimeTypes.VIDEO_H265.equals(mime) && MimeTypes.VIDEO_DOLBY_VISION.equals(format.sampleMimeType)
                && VideoPolicy.baseLayer(format.codecs,fire,1)) {
            format=format.buildUpon().setSampleMimeType(mime).setCodecs(null).build();
        }
        return super.getMediaFormat(format,mime,max,rate,noPostProcess,session);
    }
}
