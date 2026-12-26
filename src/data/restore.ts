// -------------------------------------------------------------------------------------
// Attendance restore requests (migration 53, Paul 4 Dec 2026). A restore wipes the church's
// attendance and reloads a backup, so it is asked for (Operations Lead or G-Squad
// Coordinator), approved by both the Resident Pastor and the Operations Lead (an Operations
// Lead's own request counts as theirs), and only then run by the database. All rules are in
// the database; these hooks read and call it.
// -------------------------------------------------------------------------------------
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';
import { lapsedCheck } from '../lib/saveBanner';
import type { Json } from '../lib/database.types';

export interface RestoreRequest {
  id: string;
  requested_by: string | null;
  row_count: number;
  backup_exported_at: string | null;
  first_date: string | null;
  last_date: string | null;
  status: 'pending' | 'applying' | 'applied' | 'declined' | 'withdrawn' | 'expired';
  rp_approved_by: string | null;
  ops_approved_by: string | null;
  decided_by: string | null;
  applied_count: number | null;
  created_at: string;
}

// The latest requests (the stored backup itself is never read back to the browser).
export const useRestoreRequests = () =>
  useQuery({
    queryKey: ['restore-requests'],
    queryFn: async () => {
      const { data, error } = await supabase
        .from('attendance_restore_requests')
        .select('id, requested_by, row_count, backup_exported_at, first_date, last_date, status, rp_approved_by, ops_approved_by, decided_by, applied_count, created_at')
        .order('created_at', { ascending: false })
        .limit(10);
      if (error) throw error;
      return (data ?? []) as RestoreRequest[];
    },
  });

export function useRestoreActions() {
  const qc = useQueryClient();
  const refresh = () => {
    void qc.invalidateQueries({ queryKey: ['restore-requests'] });
    void qc.invalidateQueries({ queryKey: ['attendance'] });
    void qc.invalidateQueries({ queryKey: ['attendance-count'] });
    void qc.invalidateQueries({ queryKey: ['leader-notices'] });
  };
  const request = useMutation({
    mutationFn: async (v: { rows: unknown[]; exportedAt: string }) => {
      const { data, error } = await supabase.rpc('request_attendance_restore', {
        p_rows: v.rows as unknown as Json,
        p_exported_at: v.exportedAt,
      });
      if (error) throw error;
      return data;
    },
    onSuccess: refresh,
  });
  const decide = useMutation({
    meta: { banner: { check: lapsedCheck } },
    mutationFn: async (v: { id: string; approve: boolean }) => {
      const { data, error } = await supabase.rpc('decide_attendance_restore', { p_id: v.id, p_approve: v.approve });
      if (error) throw error;
      return data;
    },
    onSuccess: refresh,
  });
  const withdraw = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase.rpc('withdraw_attendance_restore', { p_id: id });
      if (error) throw error;
    },
    onSuccess: refresh,
  });
  return { request, decide, withdraw };
}
