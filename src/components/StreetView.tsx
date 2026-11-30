"use client";

import { useEffect, useRef, useState } from "react";
import { loadMapsLibrary } from "@/lib/google-maps";

// Google bills a Dynamic Street View load each time a StreetViewPanorama is
// constructed, so this creates exactly one per mount and switches rounds
// with setPano() instead. Keep it mounted for the whole game (hide it,
// don't unmount it) so a game costs one load per player.
export function StreetView({ panoId, resetKey }: { panoId: string | null; resetKey: number }) {
  const containerRef = useRef<HTMLDivElement>(null);
  const panoramaRef = useRef<google.maps.StreetViewPanorama | null>(null);
  const panoIdRef = useRef(panoId);
  const [heading, setHeading] = useState(0);

  useEffect(() => {
    panoIdRef.current = panoId;
  }, [panoId]);

  useEffect(() => {
    let cancelled = false;
    loadMapsLibrary("streetView").then(({ StreetViewPanorama }) => {
      if (cancelled || !containerRef.current || panoramaRef.current) return;
      panoramaRef.current = new StreetViewPanorama(containerRef.current, {
        pano: panoIdRef.current ?? undefined,
        pov: { heading: 0, pitch: 0 },
        zoom: 0,
        // These would give the answer away.
        addressControl: false,
        showRoadLabels: false,
        // Not useful in a game.
        fullscreenControl: false,
        enableCloseButton: false,
        motionTracking: false,
        motionTrackingControl: false,
        imageDateControl: false,
        linksControl: true,
        clickToGo: true,
        // Google hides its compass on touch and small screens; we draw our own.
        panControl: false,
        zoomControl: true,
      });
      const panorama = panoramaRef.current;
      panorama.addListener("pov_changed", () => setHeading(panorama.getPov().heading));
    });
    return () => {
      cancelled = true;
    };
  }, []);

  // New round (panoId changes) or "return to start" (resetKey changes).
  useEffect(() => {
    const panorama = panoramaRef.current;
    if (!panorama || !panoId) return;
    panorama.setPano(panoId);
    panorama.setPov({ heading: 0, pitch: 0 });
    panorama.setZoom(0);
  }, [panoId, resetKey]);

  return (
    <>
      <div ref={containerRef} className="absolute inset-0" />
      <button
        onClick={() => panoramaRef.current?.setPov({ ...panoramaRef.current.getPov(), heading: 0 })}
        title="Face north"
        className="absolute bottom-3 left-3 z-10 h-14 w-14 rounded-full bg-black/70 shadow hover:bg-black"
      >
        <svg viewBox="-50 -50 100 100" className="h-full w-full" style={{ transform: `rotate(${-heading}deg)` }}>
          <polygon points="0,-28 8,0 -8,0" fill="#e11d48" />
          <polygon points="0,28 8,0 -8,0" fill="#e4e4e7" />
          <text y="-31" textAnchor="middle" fontSize="14" fontWeight="bold" fill="white" dominantBaseline="text-after-edge">
            N
          </text>
        </svg>
      </button>
    </>
  );
}
