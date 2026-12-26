// -------------------------------------------------------------------------------------
// KYC (Know Your Church) invitations: TECi Stage 1 sessions, the invitations sent to them,
// the duplicate check, sending, and recording who attended (migrations 46-49).
//
// Every call uses the typed Supabase client (no casts), so a column or argument mismatch
// fails the build. The database decides who may do what (RLS and the functions' role
// checks); nothing here widens that.
//   * Search as you type (review 51, K09): only names and TECi stage come back, at most 20,
//     after 2 characters. Contact details are fetched only for a person who is added.
//   * Sending: one invitation per call to the send-kyc-invite Edge Function, which claims it
//     in the database first (one resend only, failed channels only, test mode until the
//     Resident Pastor switches KYC sending on).
//   * Attendance (TECi Coordinator only): kyc_record_attended gives TECi Stage 1, never
//     lowering a stage. A new contact who matches someone on record (their email, or a phone
//     only one person has) is shown by name for the coordinator to confirm (review 52, M01).
// -------------------------------------------------------------------------------------
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';
import type { BannerCheck } from '../lib/saveBanner';
import { selectPeople } from './peopleSource';
import type { Database } from '../lib/database.types';

export type KycInvitation = Database['public']['Tables']['kyc_invitations']['Row'];
export type Channel = 'email' | 'whatsapp';

export interface KycProject {
  id: string;
  name: string;
  starts_at: string | null;
  ends_at: string | null;
  type_id: string | null;
}

export interface DuplicateMatch {
  match_email: string | null;
  match_phone: string | null;
  person_id: string;
  name: string;
  teci_stage_no: number | null;
  has_active_assignment: boolean;
  in_unit: boolean;
}

export interface InviteeInput {
  person_id?: string; // set for existing people
  invitee_name: string;
  invitee_email: string | null;
  invitee_phone: string | null;
  channels: Channel[];
}

// One search result: no contact details until the person is added.
export interface KycSearchPerson {
  id: string;
  first_name: string;
  surname: string;
  teci_stage_id: string | null;
}

// ---- Search as you type -------------------------------------------------------------

// Letters (any language), spaces, apostrophes and hyphens only: the term goes into a
// PostgREST filter, where commas, brackets and dots have meaning.
export function cleanSearchTerm(raw: string): string {
  return raw.replace(/[^\p{L}\s'-]/gu, ' ').replace(/\s+/g, ' ').trim().slice(0, 40);
}

export const useKycSearch = (term: string) => {
  const q = cleanSearchTerm(term);
  return useQuery({
    queryKey: ['people', 'kyc-search', q],
    enabled: q.length >= 2,
    staleTime: 30_000,
    queryFn: async () => {
      const { data, error } = await selectPeople('id, first_name, surname, teci_stage_id')
        .is('anonymised_at', null)
        .neq('status', 'left')
        .or(`first_name.ilike.%${q}%,surname.ilike.%${q}%`)
        .order('surname')
        .order('first_name')
        .limit(20);
      if (error) throw error;
      return (data ?? []) as KycSearchPerson[];
    },
  });
};

// Contact details for one person, only when they are added to the invite list.
export async function fetchKycContact(personId: string): Promise<{ email: string | null; phone: string | null }> {
  const { data, error } = await selectPeople('email, phones').eq('id', personId).single();
  if (error) throw error;
  return { email: data.email, phone: data.phones?.[0] ?? null };
}

// ---- Sessions and invitations ---------------------------------------------------------

// Projects of the built-in KYC event type, "TECi Stage 1 – Know Your Church" (migration 53:
// is_teci_kyc is set only on that type, by the database), newest first.
export const useKycProjects = () =>
  useQuery({
    queryKey: ['kyc-projects'],
    queryFn: async () => {
      const { data: types, error: typeErr } = await supabase.from('project_types').select('id').eq('is_teci_kyc', true);
      if (typeErr) throw typeErr;
      if (!types || types.length === 0) return [];
      const { data, error } = await supabase
        .from('projects')
        .select('id, name, starts_at, ends_at, type_id')
        .in('type_id', types.map((t) => t.id))
        .eq('is_sunday_service', false)
        .order('starts_at', { ascending: false });
      if (error) throw error;
      return (data ?? []) as KycProject[];
    },
  });

export const useKycInvitations = (projectId: string | undefined) =>
  useQuery({
    queryKey: ['kyc-invitations', projectId],
    enabled: !!projectId,
    queryFn: async () => {
      const { data, error } = await supabase
        .from('kyc_invitations')
        .select('*')
        .eq('project_id', projectId!)
        .order('created_at', { ascending: false });
      if (error) throw error;
      return data ?? [];
    },
  });

// Whether KYC sending is live (switched on by the Resident Pastor) or in test mode.
export const useKycLive = () =>
  useQuery({
    queryKey: ['kyc-settings'],
    queryFn: async () => {
      const { data, error } = await supabase.from('kyc_settings').select('live, switched_at, test_phones').maybeSingle();
      if (error) throw error;
      return { live: data?.live ?? false, switchedAt: data?.switched_at ?? null, testPhones: data?.test_phones ?? [] };
    },
  });

export function useSetKycLive() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: async (patch: { live?: boolean; test_phones?: string[] }) => {
      // Refused by the database for anyone but the Resident Pastor; .select().single()
      // turns "no row changed" into an error.
      const { error } = await supabase.from('kyc_settings').update(patch).not('church_id', 'is', null).select('live').single();
      if (error) throw error;
    },
    onSuccess: () => qc.invalidateQueries({ queryKey: ['kyc-settings'] }),
  });
}

// What one Edge Function call came back with. "held" = test mode held it back unsent.
export interface SendResult {
  id: string;
  status: 'sent' | 'partial' | 'failed' | 'held' | 'refused';
  message?: string;
}

// The Edge Function's own message on a non-2xx answer, when it gives one.
async function functionError(error: unknown): Promise<{ message: string; reason?: string }> {
  const ctx = (error as { context?: Response }).context;
  const body = ctx ? ((await ctx.json().catch(() => null)) as { error?: string; reason?: string } | null) : null;
  return { message: body?.error ?? 'The sending service could not be reached. Try again later.', reason: body?.reason };
}

async function sendOne(id: string): Promise<SendResult> {
  const { data, error } = await supabase.functions.invoke('send-kyc-invite', { body: { kyc_invitation_id: id } });
  if (error) {
    const { message, reason } = await functionError(error);
    return { id, status: reason === 'test_mode' ? 'held' : reason ? 'refused' : 'failed', message };
  }
  const d = (data ?? {}) as { status?: SendResult['status']; already_sent?: boolean };
  return { id, status: d.already_sent ? 'sent' : (d.status ?? 'sent') };
}

// What the banner says when a call worked but some messages did not go. 'held' (test mode) is
// not a failure: the list on the page explains it.
export function unsentProblem(results: SendResult[]): BannerCheck {
  const bad = results.filter((r) => r.status === 'failed' || r.status === 'partial' || r.status === 'refused').length;
  if (bad === 0) return null;
  return { title: `Invitations saved, but ${bad} of ${results.length} not fully sent`, detail: 'The list on this page shows which ones.' };
}

function resendProblem(data: unknown): BannerCheck {
  const r = data as SendResult;
  if (r.status === 'sent') return null;
  if (r.status === 'held') return 'none';
  return { title: r.status === 'partial' ? 'Invitation only partly sent' : 'Invitation not sent', detail: r.message };
}

// Save a batch of invitees for a session, then send each one. A failure for one invitee
// does not stop the others; one at a time keeps within the email and WhatsApp limits.
export const useSendKycInvites = () => {
  const qc = useQueryClient();
  return useMutation({
    // The list is saved even when an email or WhatsApp message fails, so say which happened.
    meta: { banner: { saved: 'Invitations saved', notSaved: 'Invitations not saved', check: (d) => unsentProblem((d as { results: SendResult[] }).results) } },
    mutationFn: async ({ projectId, invitees }: { projectId: string; invitees: InviteeInput[] }) => {
      // Church, author and starting state are set by the database (migrations 47-49).
      const rows = invitees.map((inv) => ({
        project_id: projectId,
        person_id: inv.person_id ?? null,
        invitee_name: inv.invitee_name,
        invitee_email: inv.invitee_email,
        invitee_phone: inv.invitee_phone,
        channels: inv.channels,
      }));
      const { data: inserted, error } = await supabase.from('kyc_invitations').insert(rows).select('id');
      if (error) throw error;
      const results: SendResult[] = [];
      for (const r of inserted ?? []) results.push(await sendOne(r.id));
      return { results };
    },
    onSettled: (_d, _e, v) => qc.invalidateQueries({ queryKey: ['kyc-invitations', v.projectId] }),
  });
};

// The one resend: the database sends only the channels that failed, and refuses a second.
export const useResendKycInvite = (projectId: string | undefined) => {
  const qc = useQueryClient();
  return useMutation({
    meta: { banner: { saved: 'Invitation sent', notSaved: 'Invitation not sent', check: resendProblem } },
    mutationFn: sendOne,
    onSettled: () => qc.invalidateQueries({ queryKey: ['kyc-invitations', projectId] }),
  });
};

// Can this invitation still be resent? (Mirrors kyc_claim_send; the database decides.)
export function resendState(inv: Pick<KycInvitation, 'status' | 'attempts'>): 'can_resend' | 'used' | 'none' {
  if (inv.status !== 'failed' && inv.status !== 'partial') return 'none';
  return inv.attempts < 2 ? 'can_resend' : 'used';
}

// ---- Duplicate check and attendance ------------------------------------------------------

// Contacts against people already on record in the caller's church (at most 50).
export async function checkKycDuplicates(contacts: { email?: string; phone?: string }[]): Promise<DuplicateMatch[]> {
  // Sent as a JSON array: the function reads it with jsonb_to_recordset.
  const { data, error } = await supabase.rpc('kyc_duplicate_check', { p_contacts: contacts });
  if (error) throw new Error(error.message);
  // The function returns jsonb, so the generated type is Json; narrow it to our shape.
  return (data as unknown as DuplicateMatch[] | null) ?? [];
}

// What recording attendance did, in words for the screen.
export const ATTENDED_OUTCOME: Record<string, string> = {
  confirm: 'Waiting for you to confirm the match',
  stage_set: 'Recorded at TECi Stage 1',
  added: 'Added to the system at TECi Stage 1',
  linked_existing: 'Matched to their existing record',
  already_in_teci: 'Already in TECi: stage kept',
};

export const useRecordAttended = (projectId: string | undefined) => {
  const qc = useQueryClient();
  return useMutation({
    // 'confirm': nothing is recorded yet; the screen is asking who they are.
    meta: { banner: { check: (d) => ((d as { outcome: string }).outcome === 'confirm' ? 'none' : null) } },
    mutationFn: async (v: { invitationId: string; firstName?: string; surname?: string; confirmPerson?: string; addNew?: boolean }) => {
      const { data, error } = await supabase.rpc('kyc_record_attended', {
        p_invitation_id: v.invitationId,
        p_first_name: v.firstName,
        p_surname: v.surname,
        p_confirm_person: v.confirmPerson,
        p_add_new: v.addNew ?? false,
      });
      if (error) throw error;
      // outcome 'confirm': nothing recorded yet; name is the person they may be.
      return data as unknown as { person_id: string; outcome: string; name?: string };
    },
    onSuccess: () => {
      void qc.invalidateQueries({ queryKey: ['kyc-invitations', projectId] });
      void qc.invalidateQueries({ queryKey: ['people'] });
    },
  });
};

// "Ada Grace Test" -> first name "Ada", surname "Grace Test": a starting point the
// coordinator can correct before a new person is added.
export function splitName(full: string): { firstName: string; surname: string } {
  const parts = full.trim().split(/\s+/);
  return { firstName: parts[0] ?? '', surname: parts.slice(1).join(' ') };
}
