#!/usr/bin/env python3
"""按真实时间写入合成画面和两路 PCM，以产品写入器导出 MP4 并回读同步标记。"""

import argparse
import hashlib
import json
import math
from pathlib import Path
import shutil
import subprocess
import tempfile


def read_json(path):
    return json.loads(path.read_text())


def write_json(path, content):
    path.write_text(json.dumps(content, ensure_ascii=False, indent=2) + "\n")


def checksum(path):
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def presentation_intervals(ffprobe, source):
    result = subprocess.check_output([ffprobe, "-v", "error", "-select_streams", "v:0", "-show_frames",
                                      "-show_entries", "frame=best_effort_timestamp_time", "-of", "json", str(source)])
    frames = json.loads(result)["frames"]
    times = [float(frame["best_effort_timestamp_time"]) for frame in frames if "best_effort_timestamp_time" in frame]
    if len(times) < 2:
        raise RuntimeError("独立解码器没有读到足够的视频时间戳")
    intervals = sorted((b - a) * 1000 for a, b in zip(times, times[1:]))
    def percentile(fraction):
        return intervals[max(0, math.ceil(len(intervals) * fraction) - 1)]
    return {"frameTimestamps": len(times), "firstPTS": times[0], "lastPTS": times[-1], "sampleCount": len(intervals),
            "medianMS": percentile(0.5), "p95MS": percentile(0.95), "p99MS": percentile(0.99),
            "maxMS": intervals[-1], "over50ms": sum(ms > 50 for ms in intervals)}


def playback_details(directory, source, markers):
    result = {"sha256": checksum(source), "fileBytes": source.stat().st_size}
    if ffprobe := shutil.which("ffprobe"):
        fields = "stream=codec_name,codec_type,width,height,sample_rate,channels,nb_read_frames,nb_frames,duration,avg_frame_rate:format=duration,size"
        probe = subprocess.check_output([ffprobe, "-v", "error", "-count_frames", "-show_entries", fields, "-of", "json", str(source)])
        result["ffprobe"] = json.loads(probe)
        result["videoPresentationIntervals"] = presentation_intervals(ffprobe, source)
    if ffmpeg := shutil.which("ffmpeg"):
        excerpts = []
        for marker in markers:
            label = f"marker-{marker}s.mp4"
            destination = directory / label
            # These short re-encodes are for watching. All timing measurements use source.
            subprocess.run([ffmpeg, "-hide_banner", "-loglevel", "error", "-nostdin", "-y",
                            "-ss", str(marker - 0.65), "-i", str(source), "-t", "1.5",
                            "-c:v", "libx264", "-crf", "16", "-c:a", "aac", "-b:a", "128k",
                            "-movflags", "+faststart", str(destination)], check=True)
            excerpts.append({"sourceMarkerSeconds": marker, "sourceStartSeconds": marker - 0.65,
                             "file": label, "bytes": destination.stat().st_size})
        result["playbackExcerpts"] = excerpts
    write_json(directory / "playback.json", result)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path, help="专用输出目录，长测 MP4 和测量数据写在这里")
    parser.add_argument("--seconds", type=int, default=1800, help="实际经过秒数，8–1800，默认 1800")
    parser.add_argument("--analyze-existing", action="store_true", help="只对该目录的现有合成成片重新测量")
    args = parser.parse_args()

    root = Path(__file__).resolve().parents[1]
    fixtures = root / "Tests" / "RecordingHostFixture"
    media = root / "Sources" / "Shoubian" / "Recording" / "RecordingMedia.swift"
    destination = args.directory.resolve()
    source = destination / "synthetic-sync.mp4"
    capture = destination / "capture.json"
    if args.analyze_existing:
        if not source.is_file() or not capture.is_file():
            parser.error("缺少 synthetic-sync.mp4 或 capture.json")
        saved_report = destination / "playback.json"
        if saved_report.is_file():
            saved = read_json(saved_report)
            if source.stat().st_size != saved["fileBytes"] or checksum(source) != saved["sha256"]:
                parser.error("完整成片与原验收记录的大小或 SHA-256 不一致")
    else:
        if not 8 <= args.seconds <= 1800:
            parser.error("采集秒数应介于 8 到 1800")
        if destination.exists() and any(destination.iterdir()):
            parser.error("请为新录制指定空目录")
        destination.mkdir(parents=True, exist_ok=True)

    with tempfile.TemporaryDirectory(prefix="shoubian-avsync-build-") as work:
        common = ["xcrun", "swiftc", "-swift-version", "5", "-parse-as-library", "-O",
                  "-module-cache-path", str(Path(work) / "modules"), str(media)]
        if not args.analyze_existing:
            writer = Path(work) / "writer"
            subprocess.run([*common, str(fixtures / "AVSync.swift"), "-o", str(writer)], check=True)
            subprocess.run([str(writer), str(destination), str(args.seconds)], check=True)
        reader = Path(work) / "reader"
        subprocess.run([*common, str(fixtures / "SyncMarkers.swift"), "-o", str(reader)], check=True)
        subprocess.run([str(reader), str(destination)], check=True)
    details = read_json(capture)
    if not details["isPlayable"] or details["skippedFragments"] or details["missingAudio"]:
        raise RuntimeError("录制导出存在缺轨、跳过片段或不可播放")
    playback_details(destination, source, details["markersSeconds"])
    print(destination / "sync-markers.json")


if __name__ == "__main__":
    main()
