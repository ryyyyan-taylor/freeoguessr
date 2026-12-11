import { useEffect, useState } from "react";

const BURST_SAMPLES = 5;
const BURST_GAP_MS = 100;
const RESYNC_MS = 30_000;
const KEPT_SAMPLES = 8;

interface Sample {
  offset: number;
  rtt: number;
}

async function measure(): Promise<Sample | null> {
  const t0 = Date.now();
  const res = await fetch("/api/time", { cache: "no-store" }).catch(() => null);
  const t1 = Date.now();
  if (!res?.ok) return null;
  const { now } = (await res.json()) as { now: string };
  return { offset: Date.parse(now) - (t0 + t1) / 2, rtt: t1 - t0 };
}

// Server time minus local time, or null until the first sample. Assumes the
// request's two legs take equally long, so the fastest round trip has the
// least error; keeping that sample also stops the offset jumping around.
export function useServerClock() {
  const [offset, setOffset] = useState<number | null>(null);

  useEffect(() => {
    let stopped = false;
    let samples: Sample[] = [];

    const sample = async () => {
      const s = await measure();
      if (!s || stopped) return;
      samples = [...samples, s].slice(-KEPT_SAMPLES);
      setOffset(samples.reduce((best, x) => (x.rtt < best.rtt ? x : best)).offset);
    };

    const burst = async () => {
      for (let i = 0; i < BURST_SAMPLES && !stopped; i++) {
        await sample();
        await new Promise((r) => setTimeout(r, BURST_GAP_MS));
      }
    };

    burst();
    const interval = setInterval(sample, RESYNC_MS);
    // A sleeping tab's clock can drift, so start over when it wakes.
    const onVisible = () => {
      if (document.visibilityState !== "visible") return;
      samples = [];
      burst();
    };
    document.addEventListener("visibilitychange", onVisible);
    return () => {
      stopped = true;
      clearInterval(interval);
      document.removeEventListener("visibilitychange", onVisible);
    };
  }, []);

  return offset;
}
