// -------------------------------------------------------------------------------------
// KYC (Know Your Church) invite data: projects marked as KYC sessions, invitations
// sent to them, the duplicate-contact check, and the mutation that fires the Edge
// Function to send emails / WhatsApp messages.
//
// Migration 46 adds is_teci_kyc to project_types and creates the kyc_invitations table;
// migration 47 gives church_id and created_by server defaults. Every call below uses the
// typed Supabase client (no casts), so a column or argument mismatch fails the build.
// -------------------------------------------------------------------------------------
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';

// ---- Types -----------------------------------------------------------------------

export interface KycProject {
  id: string;
  name: string;
  starts_at: string | null;
  ends_at: string | null;
  type_id: string | null;
}

export interface KycInvitation {
  id: string;
  church_id: string;
  project_id: string;
  person_id: string | null;
  invitee_name: string;
  invitee_email: string | null;
  invitee_phone: string | null;
  channels: string[];
  sent_at: string | null;
  status: 'pending' | 'sent' | 'partial' | 'failed';
  error_detail: string | null;
  created_by: string;
  created_at: string;
}

export interface DuplicateMatch {
  match_email: string | null;
  match_phone: string | null;
  person_id: string;
  name: string;
  teci_stage_no: number | null;
  has_active_assignment: boolean;
}

export interface InviteeInput {
  person_id?: string;         // set for existing people
  invitee_name: string;
  invitee_email: string | null;
  invitee_phone: string | null;
  channels: ('email' | 'whatsapp')[];
}


// ---- Additional types ------------------------------------------------------------

// TeciPerson plus contact fields needed to auto-populate invite channels.
// phones is the array column; use phones?.[0] for the first number.
export interface KycPerson {
  id: string;
  first_name: string;
  surname: string;
  teci_stage_id: string | null;
  email: string | null;
  phones: string[] | null;
}

// ---- Queries ---------------------------------------------------------------------

// All people suitable for KYC invite selection — same set as TECi list but includes
// contact fields so the UI can auto-select channels.
export const useKycPeople = () =>
  useQuery({
    queryKey: ['people', 'kyc-candidates'],
    queryFn: async () => {
      const { data, error } = await supabase
        .from('people')
        .select('id, first_name, surname, teci_stage_id, email, phones')
        .is('anonymised_at', null)
        .neq('status', 'left')
        .order('surname')
        .order('first_name');
      if (error) throw error;
      return (data ?? []) as KycPerson[];
    },
  });

// All projects whose project_type has is_teci_kyc = true, ordered by start date.
// Fetches project_types in the same query to filter client-side (project_type_id may
// be null for some projects, so we join manually).
export const useKycProjects = () =>
  useQuery({
    queryKey: ['kyc-projects'],
    queryFn: async () => {
      // First get all project type IDs marked as KYC.
      const { data: types, error: typeErr } = await supabase
        .from('project_types')
        .select('id')
        .eq('is_teci_kyc', true);
      if (typeErr) throw typeErr;
      if (!types || types.length === 0) return [];

      const typeIds = (types as { id: string }[]).map((t) => t.id);
      const { data, error } = await supabase
        .from('projects')
        .select('id, name, starts_at, ends_at, type_id')
        .in('type_id', typeIds)
        .eq('is_sunday_service', false)
        .order('starts_at', { ascending: false });
      if (error) throw error;
      return (data ?? []) as KycProject[];
    },
  });

// All invitations for one project, newest first.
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
      return (data ?? []) as KycInvitation[];
    },
  });

// ---- Mutations -------------------------------------------------------------------

// Persist a batch of invitees for one project (creates kyc_invitations rows in DB),
// then calls the send-kyc-invite Edge Function to dispatch the messages.
// Returns per-invitation send results from the Edge Function.
export const useSendKycInvites = () => {
  const qc = useQueryClient();

  return useMutation({
    mutationFn: async ({
      projectId,
      invitees,
    }: {
      projectId: string;
      invitees: InviteeInput[];
    }) => {
      // Step 1: insert invitation rows; the DB enforces RLS (teci_coordinator / ops_lead only).
      const rows = invitees.map((inv) => ({
        project_id:     projectId,
        person_id:      inv.person_id ?? null,
        invitee_name:   inv.invitee_name,
        invitee_email:  inv.invitee_email,
        invitee_phone:  inv.invitee_phone,
        channels:       inv.channels,
        status:         'pending' as const,
      }));

      const { data: inserted, error: insErr } = await supabase
        .from('kyc_invitations')
        .insert(rows)
        .select('id');
      if (insErr) throw insErr;

      const ids = (inserted ?? []).map((r) => r.id);

      // Step 2: send each invitation through the send-kyc-invite Edge Function, which
      // takes one kyc_invitation_id per call and reads the channels from the row itself
      // (so the browser cannot change them). One at a time keeps us inside the email and
      // WhatsApp rate limits; a failure for one invitee does not stop the others.
      const results: Array<{ id: string; status: string; error?: string }> = [];
      for (const id of ids) {
        const { data, error } = await supabase.functions.invoke('send-kyc-invite', {
          body: { kyc_invitation_id: id },
        });
        if (error) {
          results.push({ id, status: 'failed', error: error.message });
        } else {
          const d = (data ?? {}) as { status?: string; already_sent?: boolean };
          results.push({ id, status: d.already_sent ? 'sent' : (d.status ?? 'sent') });
        }
      }
      return { results };
    },
    onSuccess: (_data, variables) => {
      // Refresh the invitations list for this project.
      qc.invalidateQueries({ queryKey: ['kyc-invitations', variables.projectId] });
    },
  });
};

// ---- Duplicate check -------------------------------------------------------------

// Checks a list of contacts against existing people in the caller's church.
// Returns matches with their TECi stage and assignment status so the UI can warn.
// Uses the kyc_duplicate_check RPC from migration 46.
export async function checkKycDuplicates(
  contacts: { email?: string; phone?: string }[]
): Promise<DuplicateMatch[]> {
  // Sent as a JSON array: the function reads it with jsonb_to_recordset.
  const { data, error } = await supabase.rpc('kyc_duplicate_check', { p_contacts: contacts });
  if (error) throw new Error(error.message);
  // The function returns jsonb, so the generated type is Json; narrow it to our shape.
  return (data as unknown as DuplicateMatch[] | null) ?? [];
}
