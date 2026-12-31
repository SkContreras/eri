const PRIORITY = [
  /voe/i, /yourupload/i, /mp4upload/i,
  /ok\.?ru/i,
  /filemoon|filemoon\.sx/i,
  /streamtape/i,

  /dood/i,
  /mixdrop/i,
  /hqq|netu/i,
];

function nativeResult(result) {
  if (!result || !["mp4", "hls"].includes(result.type)) return false;
  return publicServer(result.url) || eriMedia(result.url,"")?.downloadAllowed === false || (result.type === "mp4" &&
    result.downloadAllowed === false && yourUploadVideo(result.url));
}
