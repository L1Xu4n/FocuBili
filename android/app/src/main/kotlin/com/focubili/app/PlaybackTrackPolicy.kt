package com.focubili.app

import com.focubili.app.BilibiliCookiePolicy.State
import java.util.Locale

/** 集中定义播放器的视频编码兼容优先级和编码缓存键规则。 */
internal object PlaybackTrackPolicy {
    private const val AVC_TRACK_SCORE = 10_000_000_000_000L
    private const val HEVC_TRACK_SCORE = 100_000_000_000L
    private const val MAX_CODEC_CACHE_KEY_LENGTH = 40
    private const val DATA_SAVING_AUDIO_LIMIT = 140_000L
    private val softwareDecoderPrefixes = listOf("omx.google.", "c2.android.", "c2.ffmpeg.")

    /** 给 AVC/H.264 最高兼容分，HEVC 次之，未知或 AV1 编码保持最低优先级。 */
    fun compatibilityScore(codec: String): Long {
        val normalized = codec.trim().lowercase(Locale.ROOT)
        return when {
            normalized.startsWith("avc1") || normalized.startsWith("avc3") ->
                AVC_TRACK_SCORE
            normalized.startsWith("hev1") || normalized.startsWith("hvc1") ->
                HEVC_TRACK_SCORE
            else -> 0L
        }
    }

    /** 只允许等于或低于目标编号的清晰度，默认档不可用时绝不自动升到更耗流量的档位。 */
    fun isAtOrBelowPreferred(candidateQuality: Int, preferredQuality: Int): Boolean {
        return candidateQuality > 0 && candidateQuality <= preferredQuality
    }

    /** 先选目标上限以内最高档，再在同档优先兼容编码；音频继续按原分值排序。 */
    fun shouldReplaceTrack(
        candidateQuality: Int,
        candidateScore: Long,
        selectedQuality: Int,
        selectedScore: Long,
        preferredQuality: Int?,
    ): Boolean {
        if (preferredQuality == null) return candidateScore > selectedScore
        if (!isAtOrBelowPreferred(candidateQuality, preferredQuality)) return false
        return candidateQuality > selectedQuality ||
            (candidateQuality == selectedQuality && candidateScore > selectedScore)
    }

    /** 设备支持为前置条件；保留有界的同档/低档候选供解码器失败后顺序回退。 */
    fun <T> playableTracks(items: List<T>, preferred: Int, quality: (T) -> Int,
        score: (T) -> Long, supported: (T) -> Boolean): List<T> =
        items.filter { isAtOrBelowPreferred(quality(it), preferred) && supported(it) }
            .sortedWith(compareByDescending<T> { quality(it) }.thenByDescending { score(it) })

    /** 省流时在画质上限内依序比较硬解、已知低码率和兼容分，再按清晰度及编码去重。 */
    fun <T> videoTracks(
        items: List<T>,
        preferred: Int,
        dataSaver: Boolean,
        quality: (T) -> Int,
        codec: (T) -> String,
        bandwidth: (T) -> Long,
        score: (T) -> Long,
        supported: (T) -> Boolean,
        hardwareSupported: (T) -> Boolean,
    ): List<T> {
        val ordered = if (dataSaver) {
            items.filter { isAtOrBelowPreferred(quality(it), preferred) && supported(it) }
                .sortedWith(compareByDescending<T> { quality(it) }
                    .thenByDescending { hardwareSupported(it) }
                    .thenBy { bandwidth(it) <= 0 }
                    .thenBy { bandwidth(it).coerceAtLeast(0L) }
                    .thenByDescending { score(it) })
        } else {
            playableTracks(items, preferred, quality, score, supported)
        }
        return ordered.distinctBy { quality(it) to codec(it) }
    }

    /** 在已兼容的音轨里优先取最接近上限的一档，其次取最低已知码率。 */
    fun <T> dataSavingAudioTrack(items: List<T>, bandwidth: (T) -> Long): T? {
        val known = items.filter { bandwidth(it) > 0L }
        return known.filter { bandwidth(it) <= DATA_SAVING_AUDIO_LIMIT }.maxByOrNull(bandwidth)
            ?: known.minByOrNull(bandwidth)
            ?: items.firstOrNull()
    }

    /** 只有空响应可无声播放；省流模式优先选已确认支持的轨道，再尝试能力未知的轨道。 */
    fun <T : Any> dashAudioTrack(
        items: List<T?>,
        score: (T) -> Long,
        bandwidth: (T) -> Long,
        dataSavingSupport: ((T) -> AudioDecoderSupport)?,
    ): T? {
        if (items.isEmpty()) return null
        val candidates = items.filterNotNull()
        if (candidates.isEmpty()) {
            throw PlaybackSourceException("该视频的 DASH 音轨没有可用的 HTTPS 媒体地址。")
        }
        if (dataSavingSupport == null) return candidates.maxBy(score)
        val bySupport = candidates.groupBy(dataSavingSupport)
        return dataSavingAudioTrack(bySupport[AudioDecoderSupport.SUPPORTED].orEmpty(), bandwidth)
            ?: dataSavingAudioTrack(bySupport[AudioDecoderSupport.UNKNOWN].orEmpty(), bandwidth)
            ?: throw PlaybackSourceException("当前设备无法解码该视频提供的 DASH 音轨。")
    }

    /** 任一解码器通过即可播放；只有所有探测均完成且拒绝时，才认定不支持。 */
    fun <T> audioDecoderSupport(
        decoders: () -> List<T>,
        supportsFormat: (T) -> Boolean,
    ): AudioDecoderSupport {
        val available = try {
            decoders()
        } catch (_: Exception) {
            return AudioDecoderSupport.UNKNOWN
        }
        var result = AudioDecoderSupport.UNSUPPORTED
        for (decoder in available) {
            try {
                if (supportsFormat(decoder)) return AudioDecoderSupport.SUPPORTED
            } catch (_: Exception) {
                result = AudioDecoderSupport.UNKNOWN
            }
        }
        return result
    }

    /** 使用系统硬件标记，旧系统同时排除 Media3 和前缀识别的软件解码器。 */
    fun isHardwareDecoder(apiLevel: Int, name: String, hardwareAccelerated: Boolean, softwareOnly: Boolean): Boolean {
        if (apiLevel >= 29) return hardwareAccelerated
        return !softwareOnly && softwareDecoderPrefixes.none { name.startsWith(it, ignoreCase = true) }
    }

    /** 将整数、小数或分数帧率转换成可用于设备格式探测的有效值。 */
    fun frameRate(text: String): Float? {
        val parts = text.split('/')
        val value = when (parts.size) {
            1 -> parts[0].toFloatOrNull()
            2 -> {
                val numerator = parts[0].toFloatOrNull() ?: return null
                val denominator = parts[1].toFloatOrNull() ?: return null
                if (denominator <= 0f) return null
                numerator / denominator
            }
            else -> null
        }
        return value?.takeIf { it.isFinite() && it > 0f && it <= 1000f }
    }

    /** 仅处理解码器故障，HTTP、音频错误与容器损坏仍走原有恢复路径。 */
    fun isDecoderFailure(code: Int): Boolean = code in setOf(
        androidx.media3.common.PlaybackException.ERROR_CODE_DECODER_INIT_FAILED,
        androidx.media3.common.PlaybackException.ERROR_CODE_DECODING_FAILED,
        androidx.media3.common.PlaybackException.ERROR_CODE_DECODING_FORMAT_EXCEEDS_CAPABILITIES,
        androidx.media3.common.PlaybackException.ERROR_CODE_DECODING_FORMAT_UNSUPPORTED,
    )

    /** x86 桌面模拟器优先使用同步 MediaCodec，避开部分虚拟显卡异步回调造成的秒级视频帧延迟。 */
    fun shouldUseSynchronousCodec(supportedAbis: List<String>): Boolean {
        return supportedAbis.any { abi ->
            val normalized = abi.trim().lowercase(Locale.ROOT)
            normalized == "x86" || normalized == "x86_64"
        }
    }

    /** 新命名空间不复用旧版可能把低清轨道记为高清的缓存；旧字节留给既有 LRU 淘汰。 */
    fun mediaCacheKey(bvid: String, cid: Long, selectedQuality: Int, codec: String, video: Boolean): String {
        val trackType = if (video) "video" else "audio"
        return "focubili-quality-v2:$bvid:$cid:$selectedQuality:${cacheKey(codec)}:$trackType"
    }

    /** 把不可信编码名称限制成稳定安全的缓存键，空名称使用 unknown。 */
    fun cacheKey(codec: String): String {
        return codec
            .trim()
            .lowercase(Locale.ROOT)
            .replace(Regex("[^0-9a-z._-]"), "_")
            .take(MAX_CODEC_CACHE_KEY_LENGTH)
            .ifBlank { "unknown" }
    }
}

/** 区分已确认支持、探测未得出结论和明确不支持。 */
internal enum class AudioDecoderSupport { SUPPORTED, UNKNOWN, UNSUPPORTED }

/** 携带可显示的错误，以及该错误是否必须撤销已装载的课堂媒体。 */
internal class PlaybackSourceException(
    message: String,
    val revokeCourseMedia: Boolean = false,
) : Exception(message)

/** 按结构化状态识别课堂播放请求被拒绝的情况。 */
internal object CoursePlaybackSourcePolicy {
    /** 部分读取、冲突、切换和退出均不能继续授权在线课堂。 */
    fun isInvalidCookieSnapshot(state: State, partial: Boolean): Boolean =
        partial || state == State.CONFLICT || state == State.CHANGING || state == State.ANONYMOUS

    /** 代次变化或已确认无效的 Cookie 快照会使已装载的课堂媒体立即失效。 */
    fun isLoadedSessionInvalid(
        loadedGeneration: Long?,
        generationStillCurrent: Boolean,
        snapshot: BilibiliCookiePolicy.Snapshot?,
    ): Boolean = loadedGeneration != null && (!generationStillCurrent ||
        snapshot?.let { it.generation != loadedGeneration || isInvalidCookieSnapshot(it.state, it.partial) } == true)

    /** HTTP 401/403 表示认证缺失或访问被拒绝。 */
    fun isAuthorizationHttpStatus(status: Int?): Boolean = status == 401 || status == 403

    /** 媒体 CDN 的 403 可以先刷新签名地址，401 和耗尽刷新机会的 403 直接撤销。 */
    fun isMediaAuthorizationRejection(status: Int?, canRefreshForbidden: Boolean): Boolean =
        status == 401 || (status == 403 && !canRefreshForbidden)

    /** 课堂业务错误按拒绝处理，限流及服务端临时故障保留原恢复行为。 */
    fun isPlayurlRejection(code: Int?): Boolean = code != null && code != 0 &&
        code !in 500..599 && code !in -599..-500 && code !in setOf(429, -429, -799)

    /** 购买清单只接受明确的会话、权限或资源拒绝码作为撤销依据。 */
    fun isPurchaseRejection(code: Int?): Boolean = when (code) {
        -101, -401, 401, -403, 403, -404, 404 -> true
        else -> false
    }

    /** 复用购买校验，另外确认清单完整性，避免为分页异常撤销旧媒体。 */
    fun verifyPurchase(
        seasonId: Long,
        isSessionCurrent: () -> Boolean,
        loadPage: (Int) -> CoursePurchasePage,
    ) {
        var total: Int? = null
        val seen = mutableSetOf<Long>()
        var confirmedDenial = false
        try {
            CoursePurchaseGate.verify(seasonId, ensureCurrent = {
                if (!isSessionCurrent()) {
                    throw PlaybackSourceException("登录状态已变化，请重新打开课程。", revokeCourseMedia = true)
                }
                true
            }) { page ->
                val result = loadPage(page)
                if (result.total < 0 || (total != null && total != result.total) || result.items.any { it.id <= 0L }) {
                    throw PlaybackSourceException("课程购买状态数据不完整。")
                }
                total = result.total
                seen.addAll(result.items.map { it.id })
                if (seen.size > result.total) throw PlaybackSourceException("课程购买状态数据不完整。")
                val match = result.items.firstOrNull { it.id == seasonId }
                confirmedDenial = if (match == null) seen.size == result.total else match.expired || match.unavailable
                result
            }
        } catch (error: CoursePurchaseException) {
            val fallback = "无法完整确认课程购买状态，请重试。"
            throw PlaybackSourceException(if (confirmedDenial) error.message ?: fallback else fallback, confirmedDenial)
        }
    }
}

/** 保存当前网络媒体地址批次的拒绝状态，同一批次内换线或选轨时沿用。 */
internal class PlaybackMediaUrlBatch {
    var rejected: Boolean = false
        private set

    /** 只有触发立即刷新的 HTTP 错误才淘汰当前批次。 */
    fun rejectIfExpired(httpStatus: Int?): Boolean {
        val expired = PlaybackRecoveryPolicy.shouldRefreshPlayurlImmediately(httpStatus)
        if (expired) rejected = true
        return expired
    }

    /** 打开其他媒体或接纳通过校验的新网络地址后，允许重新复用。 */
    fun reset() {
        rejected = false
    }
}
