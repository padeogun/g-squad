// -------------------------------------------------------------------------------------
// Leader details and deletion requests (migration 54, Paul 4 Dec 2026).
//   * Details: a leader edits their own display name, contact details and sign-in email
//     (Profile); the G-Squad Coordinator edits another leader's (Leaders). Another leader's
//     sign-in email goes through the leader-account Edge Function, which needs the admin key.
//   * Deletion: the Coordinator or a Team Lead asks, the Operations Lead approves. A leader
//     deletion is approved through the Edge Function, which also blocks sign-in.
// The database (and the function, asking the database as the caller) decides every rule;
// these hooks only call them.
// -------------------------------------------------------------------------------------
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';
import { lapsedCheck, partlySaved } from '../lib/saveBanner';

// The function returns { error } with a non-2xx status: surface that sentence.
async function invokeAccount(body: Record<string, unknown>): Promise<string> {
  const { data, error } = await supabase.functions.invoke('leader-account', { body });
  if (error) {
    let msg = error.message;
    let partial = false;
    try {
      const ctx = (error as { context?: Response }).context;
      const j = ctx ? await ctx.json() : null;
      if (j?.error) msg = String(j.error);
      partial = j?.partial === true;
    } catch {
      /* keep the generic message */
    }
    // `partial`: the function finished some of its steps before this one failed.
    throw partial ? partlySaved(new Error(msg)) : new Error(msg);
  }
  return String((data as { status?: string } | null)?.status ?? 'ok');
}

export const useLeaderContact = (userId: string | undefined) =>
  useQuery({
    queryKey: ['leader-contact', userId],
    enabled: !!userId,
    queryFn: async () => {
      const { data, error } = await supabase.rpc('leader_contact', { p_user: userId! });
      if (error) throw error;
      return data?.[0] ?? null;
    },
  });

export const useCanChangeSigninEmail = (userId: string | undefined, isSelf: boolean) =>
  useQuery({
    queryKey: ['can-change-signin', userId],
    enabled: !!userId && !isSelf,
    queryFn: async () => {
      const { data, error } = await supabase.rpc('can_change_signin_email', { p_user: userId! });
      if (error) throw error;
      return data === true;
    },
  });

export function useLeaderDetailsChange(userId: string, isSelf: boolean) {
  const qc = useQueryClient();
  const refresh = () => {
    void qc.invalidateQueries({ queryKey: ['leaders'] });
    void qc.invalidateQueries({ queryKey: ['me'] });
    void qc.invalidateQueries({ queryKey: ['leader-contact', userId] });
  };
  const rename = useMutation({
    mutationFn: async (name: string) => {
      const { error } = await supabase.from('app_users').update({ display_name: name.trim() }).eq('id', userId).select('id').single();
      if (error) throw error;
    },
    onSuccess: refresh,
  });
  const contact = useMutation({
    mutationFn: async (v: { email: string; phones: string[] }) => {
      const { error } = await supabase.rpc('set_leader_contact', { p_user: userId, p_email: v.email, p_phones: v.phones });
      if (error) throw error;
    },
    onSuccess: refresh,
  });
  // Your own: Supabase Auth emails a confirmation (to the new address, and to the old one
  // when "secure email change" is on). Another leader's (review 57 T01, migration 55): the
  // Coordinator only asks; the Deputy Resident Pastor approves before any link is sent.
  const signin = useMutation({
    meta: { banner: { saved: 'Request sent', notSaved: 'Request not sent' } }, // nothing changes until it is confirmed
    mutationFn: async (email: string) => {
      if (isSelf) {
        const { error } = await supabase.auth.updateUser({ email: email.trim() });
        if (error) throw error;
        return 'confirmation_sent';
      }
      const { error } = await supabase.rpc('request_signin_email_change', { p_user: userId, p_email: email.trim() });
      if (error) throw error;
      return 'requested';
    },
    onSuccess: () => void qc.invalidateQueries({ queryKey: ['signin-requests'] }),
  });
  return { rename, contact, signin };
}

export interface DeletionRequest {
  id: string;
  kind: 'member' | 'leader';
  person_id: string | null;
  user_id: string | null;
  subject_name: string | null;
  reason: string | null;
  requested_by: string | null;
  status: 'pending' | 'approved' | 'applied' | 'declined' | 'withdrawn' | 'expired';
  decided_by: string | null;
  created_at: string;
}

export const useDeletionRequests = () =>
  useQuery({
    queryKey: ['deletion-requests'],
    queryFn: async () => {
      const { data, error } = await supabase
        .from('deletion_requests')
        .select('id, kind, person_id, user_id, subject_name, reason, requested_by, status, decided_by, created_at')
        .order('created_at', { ascending: false })
        .limit(30);
      if (error) throw error;
      return (data ?? []) as DeletionRequest[];
    },
  });

export function useDeletionActions() {
  const qc = useQueryClient();
  const refresh = () => {
    for (const k of ['deletion-requests', 'leaders', 'people', 'members', 'leader-notices']) void qc.invalidateQueries({ queryKey: [k] });
  };
  const askMember = useMutation({
    mutationFn: async (v: { personId: string; reason: string }) => {
      const { error } = await supabase.rpc('request_member_deletion', { p_person: v.personId, p_reason: v.reason });
      if (error) throw error;
    },
    onSuccess: refresh,
  });
  const askLeader = useMutation({
    mutationFn: async (v: { userId: string; reason: string }) => {
      const { error } = await supabase.rpc('request_leader_deletion', { p_user: v.userId, p_reason: v.reason });
      if (error) throw error;
    },
    onSuccess: refresh,
  });
  // Approving a leader deletion also blocks sign-in, so it goes through the Edge Function;
  // a member is anonymised by the database directly. Declining is the same for both.
  const decide = useMutation({
    meta: { banner: { check: lapsedCheck } },
    mutationFn: async (v: { request: DeletionRequest; approve: boolean }) => {
      if (v.approve && v.request.kind === 'leader') return invokeAccount({ action: 'approve_leader_deletion', request_id: v.request.id });
      const { data, error } = await supabase.rpc('decide_deletion', { p_id: v.request.id, p_approve: v.approve });
      if (error) throw error;
      return String(data);
    },
    onSuccess: refresh,
  });
  const withdraw = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase.rpc('withdraw_deletion', { p_id: id });
      if (error) throw error;
    },
    onSuccess: refresh,
  });
  return { askMember, askLeader, decide, withdraw };
}

// Sign-in email changes asked for by the Coordinator (review 57 T01). The new address is
// never read here; only the Deputy Resident Pastor's approval (through the Edge Function) uses it.
export interface SigninRequest { id: string; user_id: string; requested_by: string | null; status: string; created_at: string }

export const useSigninRequests = () =>
  useQuery({
    queryKey: ['signin-requests'],
    queryFn: async () => {
      const { data, error } = await supabase
        .from('signin_email_requests')
        .select('id, user_id, requested_by, status, created_at')
        .order('created_at', { ascending: false })
        .limit(20);
      if (error) throw error;
      return (data ?? []) as SigninRequest[];
    },
  });

export function useSigninDecision() {
  const qc = useQueryClient();
  const refresh = () => {
    void qc.invalidateQueries({ queryKey: ['signin-requests'] });
    void qc.invalidateQueries({ queryKey: ['leader-notices'] });
  };
  const approve = useMutation({
    mutationFn: (id: string) => invokeAccount({ action: 'approve_signin_change', request_id: id }),
    onSuccess: refresh,
  });
  const decline = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase.rpc('decline_signin_email_change', { p_id: id });
      if (error) throw error;
    },
    onSuccess: refresh,
  });
  return { approve, decline };
}
