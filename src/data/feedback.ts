// -------------------------------------------------------------------------------------
// In-app feedback: saves a leader's feedback to app_feedback (migration 46) and loads
// the review list for the Operations Lead and G-Squad Coordinator.
// -------------------------------------------------------------------------------------
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';


export type FeedbackCategory = 'bug' | 'suggestion' | 'question' | 'other';

export interface AppFeedback {
  id: string;
  church_id: string;
  submitted_by: string;
  page_path: string | null;
  category: FeedbackCategory;
  body: string;
  created_at: string;
}

// All feedback for this church — the RLS only returns rows the caller can see
// (everyone gets their own; Ops Lead / Coordinator see all).
export const useFeedbackList = () =>
  useQuery({
    queryKey: ['app-feedback'],
    queryFn: async () => {
      const { data, error } = await supabase
        .from('app_feedback')
        .select('*')
        .order('created_at', { ascending: false });
      if (error) throw error;
      return (data ?? []) as AppFeedback[];
    },
  });

export const useSubmitFeedback = () => {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: async ({
      category,
      body,
      pagePath,
    }: {
      category: FeedbackCategory;
      body: string;
      pagePath: string;
    }) => {
      const { error } = await supabase.from('app_feedback').insert({
        category,
        body,
        page_path: pagePath,
      });
      if (error) throw error;
    },
    onSuccess: () => {
      qc.invalidateQueries({ queryKey: ['app-feedback'] });
    },
  });
};

// The page address without record ids (a person's or event's id can sit in the path), so
// feedback never carries a link to someone's record (review 51, K10).
export function safePagePath(path: string): string {
  return path.replace(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/gi, ':id').slice(0, 200);
}
