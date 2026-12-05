"use client";

import { useSyncExternalStore } from "react";

const KEY = "chat.user";
const listeners = new Set<() => void>();

function emit() {
  listeners.forEach((l) => l());
}

function subscribe(cb: () => void) {
  listeners.add(cb);
  window.addEventListener("storage", cb);
  return () => {
    listeners.delete(cb);
    window.removeEventListener("storage", cb);
  };
}

export function useUser(): string | null | undefined {
  return useSyncExternalStore(
    subscribe,
    () => localStorage.getItem(KEY),
    () => undefined,
  );
}

export function signIn(name: string) {
  localStorage.setItem(KEY, name);
  emit();
}

export function signOut() {
  localStorage.removeItem(KEY);
  emit();
}

export function validateUserName(name: string): string | null {
  const n = [...name].length;
  if (n < 1 || n > 64) return "Use 1 to 64 characters.";
  if (/\p{Cc}/u.test(name)) return "No control characters.";
  return null;
}
