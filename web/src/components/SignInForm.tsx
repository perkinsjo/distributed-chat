"use client";

import { useEffect, useState } from "react";
import { useRouter } from "next/navigation";
import { signIn, useUser, validateUserName } from "@/lib/session";
import { MessageIcon } from "./icons";

export default function SignInForm() {
  const user = useUser();
  const router = useRouter();
  const [name, setName] = useState("");
  const [touched, setTouched] = useState(false);

  useEffect(() => {
    if (user) router.replace("/rooms");
  }, [user, router]);

  const error = validateUserName(name.trim());

  const submit = (e: React.FormEvent) => {
    e.preventDefault();
    setTouched(true);
    if (error) return;
    signIn(name.trim());
  };

  return (
    <form onSubmit={submit} className="signin">
      <div className="signin__head">
        <span className="brand__mark brand__mark--lg">
          <MessageIcon />
        </span>
        <div>
          <h1 className="signin__title">Live Chat</h1>
          <p className="signin__sub">CS6650 Group 14 · Distributed Live Chat</p>
        </div>
      </div>

      <label className="field">
        <span className="field__label">Your name</span>
        <input
          autoFocus
          value={name}
          onChange={(e) => setName(e.target.value)}
          placeholder="e.g. alice"
          autoComplete="username"
          className="input input--lg"
        />
        {touched && error && <span className="field__error">{error}</span>}
      </label>

      <button type="submit" className="btn btn--primary btn--lg btn--block">
        Continue
      </button>
      <p className="signin__note">
        No passwords in this version: the name you pick is your identity.
      </p>
    </form>
  );
}
