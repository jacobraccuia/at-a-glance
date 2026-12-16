import { useRef, useState, type PointerEvent as ReactPointerEvent } from "react";

// Mail-style swipe gesture for a task row:
// - Swipe left a short way -> archive. Swipe left further -> delete.
// - Swipe right a short distance -> Tomorrow.
// - Swipe right further past a second threshold -> Next week.
//   (3 days), mirroring Mail's "swipe further for a different action" feel.
//
// This is additive, not a replacement: the existing tap-driven action
// buttons keep working exactly as before for anyone who doesn't swipe
// (mouse users, accessibility, discoverability).

export type SwipeStage = "none" | "left" | "left-far" | "right-near" | "right-mid" | "right-far";

const LEFT_ARCHIVE = 100;
const LEFT_DELETE = 200;
const RIGHT_NEAR_THRESHOLD = 60;
const RIGHT_FAR_THRESHOLD = 120;
const RIGHT_3_NEAR = 60;
const RIGHT_3_MID = 120;
const RIGHT_3_FAR = 180;
const MAX_DRAG = 180;
const MAX_DRAG_3 = 240;
// A touch/mouse move smaller than this (in either axis) doesn't yet commit
// to being a horizontal swipe vs. a vertical page scroll.
const AXIS_LOCK_DISTANCE = 24;

function stageFor(x: number, zones: 2 | 3): SwipeStage {
  if (x <= -LEFT_DELETE) return "left-far";
  if (x <= -LEFT_ARCHIVE) return "left";
  if (zones === 3) {
    if (x >= RIGHT_3_FAR) return "right-far";
    if (x >= RIGHT_3_MID) return "right-mid";
    if (x >= RIGHT_3_NEAR) return "right-near";
    return "none";
  }
  if (x >= RIGHT_FAR_THRESHOLD) return "right-far";
  if (x >= RIGHT_NEAR_THRESHOLD) return "right-near";
  return "none";
}

interface Options {
  onSwipeLeft?: () => void;
  onSwipeLeftFar?: () => void;
  onSwipeRightNear?: () => void;
  onSwipeRightMid?: () => void;
  onSwipeRightFar?: () => void;
  /** 3 zones when a short swipe can mean Today. */
  zones?: 2 | 3;
  /** Later has no further place, so a right drag does not move the row. */
  allowRight?: boolean;
  disabled?: boolean;
  /** True only after the drag is far enough to commit, so a short swipe can still change buckets. */
  onCommitChange?: (committed: boolean) => void;
}

export function useSwipeRow({
  onSwipeLeft,
  onSwipeLeftFar,
  onSwipeRightNear,
  onSwipeRightMid,
  onSwipeRightFar,
  zones = 2,
  allowRight = true,
  disabled,
  onCommitChange,
}: Options) {
  const [dragX, setDragX] = useState(0);
  const [dragging, setDragging] = useState(false);
  const pointerId = useRef<number | null>(null);
  const startX = useRef(0);
  const startY = useRef(0);
  const axis = useRef<"none" | "horizontal" | "vertical">("none");
  const travelY = useRef(0);

  function reset() {
    pointerId.current = null;
    axis.current = "none";
    travelY.current = 0;
    setDragging(false);
    setDragX(0);
  }

  function onPointerDown(e: ReactPointerEvent) {
    if (disabled) return;
    if (e.pointerType === "mouse" && e.button !== 0) return;
    pointerId.current = e.pointerId;
    startX.current = e.clientX;
    startY.current = e.clientY;
    axis.current = "none";
  }

  function onPointerMove(e: ReactPointerEvent) {
    if (pointerId.current !== e.pointerId) return;
    const dx = e.clientX - startX.current;
    const dy = e.clientY - startY.current;
    travelY.current = dy;
    if (Math.abs(dy) > 16 && Math.abs(dy) > Math.abs(dx) * 0.8) {
      axis.current = "vertical";
    } else if (axis.current === "none") {
      if (Math.abs(dx) < AXIS_LOCK_DISTANCE && Math.abs(dy) < AXIS_LOCK_DISTANCE) return;
      axis.current = Math.abs(dx) > 72 && Math.abs(dx) > Math.abs(dy) * 3.2 ? "horizontal" : "vertical";
    }
    if (axis.current === "vertical") return;
    e.preventDefault();
    setDragging(true);
    const limit = !allowRight ? 0 : zones === 3 ? MAX_DRAG_3 : MAX_DRAG;
    const next = Math.max(-320, Math.min(limit, dx));
    setDragX(next);
    const rightStart = zones === 3 ? RIGHT_3_NEAR : RIGHT_NEAR_THRESHOLD;
    onCommitChange?.(next <= -LEFT_ARCHIVE || next >= rightStart);
  }

  function onPointerUp(e: ReactPointerEvent) {
    if (pointerId.current !== e.pointerId) return;
    const finalStage = stageFor(dragX, zones);
    const scrolled = axis.current !== "horizontal" || Math.abs(travelY.current) > 36;
    onCommitChange?.(!scrolled && finalStage !== "none");
    reset();
    if (scrolled) return;
    if (finalStage === "left-far") onSwipeLeftFar?.();
    else if (finalStage === "left") onSwipeLeft?.();
    else if (finalStage === "right-far") onSwipeRightFar?.();
    else if (finalStage === "right-mid") onSwipeRightMid?.();
    else if (finalStage === "right-near") onSwipeRightNear?.();
  }

  function onPointerCancel(e: ReactPointerEvent) {
    if (pointerId.current !== e.pointerId) return;
    onCommitChange?.(false);
    reset();
  }

  return {
    dragX,
    dragging,
    stage: stageFor(dragX, zones),
    handlers: { onPointerDown, onPointerMove, onPointerUp, onPointerCancel },
  };
}
