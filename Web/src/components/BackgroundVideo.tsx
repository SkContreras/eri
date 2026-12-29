import { backgroundPlayback } from './backgroundPlayback';

export default function BackgroundVideo({ hero = false }: { hero?: boolean }) {
  const style = hero ? 'blur-[2.5px] bg-[#302d48]' : 'blur-xl opacity-40 bg-[#8583a5]';
  return (
    <video
      ref={backgroundPlayback}
      aria-hidden="true"
      preload="none"
      muted
      loop
      playsInline
      className={`absolute inset-0 w-full h-full object-cover object-[65%] lg:object-center z-0 ${style}`}
    />
  );
}
