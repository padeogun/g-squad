// -------------------------------------------------------------------------------------
// KYC (Know Your Church) invite data: projects marked as KYC sessions, invitations
// sent to them, the duplicate-contact check, and the mutation that fires the Edge
// Function to send emails / WhatsApp messages.
//
// Migration 46 adds is_teci_kyc to project_types and creates the kyc_invitations table.
// -------------------------------------------------------------------------------------
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';

// ---- Types -----------------------------------------------------------------------

export interface KycProject {
  id: string;
  name: string;
  starts_at: string | null;
  ends_at: string | null;
  project_type_id: string | null;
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

// Migration 46 adds new tables and columns not yet in database.types.ts.
// Use this alias until `npm run db:types` is re-run after applying the migration.
// eslint-disable-next-line @typescript-eslint/no-explicit-any
const db = supabase as any;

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
      const { data: types, error: typeErr } = await db
        .from('project_types')
        .select('id')
        .eq('is_teci_kyc', true);
      if (typeErr) throw typeErr;
      if (!types || types.length === 0) return [];

      const typeIds = (types as { id: string }[]).map((t) => t.id);
      const { data, error } = await db
        .from('projects')
        .select('id, name, starts_at, ends_at, project_type_id')
        .in('project_type_id', typeIds)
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
      const { data, error } = await db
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

      const { data: inserted, error: insErr } = await db
        .from('kyc_invitations')
        .insert(rows)
        .select('id');
      if (insErr) throw insErr;

      const ids = (inserted ?? []).map((r: { id: string }) => r.id);

      // Step 2: call the Edge Function to send messages.
      const { data: { session }, error: sessErr } = await supabase.auth.getSession();
      if (sessErr || !session) throw new Error('Not authenticated');

      const res = await fetch(
        `${import.meta.env.VITE_SUPABASE_URL}/functions/v1/send-kyc-invite`,
        {
          method: 'POST',
          headers: {
            'Content-Type': 'application/json',
            Authorization: `Bearer ${session.access_token}`,
          },
          body: JSON.stringify({ invitation_ids: ids }),
        }
      );

      if (!res.ok) {
        const txt = await res.text().catch(() => 'unknown error');
        throw new Error(`Send failed: ${txt}`);
      }

      return (await res.json()) as { results: Array<{ id: string; status: string }> };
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
  // kyc_duplicate_check added in migration 46; cast past generated types until db:types runs.
  type RpcFn = (fn: string, args: Record<string, unknown>) => Promise<{
    data: unknown;
    error: { message: string } | null;
  }>;
  const { data, error } = await (supabase.rpc as unknown as RpcFn)(
    'kyc_duplicate_check',
    { p_contacts: JSON.stringify(contacts) },
  );
  if (error) throw new Error(error.message);
  return (data as DuplicateMatch[]) ?? [];
}
