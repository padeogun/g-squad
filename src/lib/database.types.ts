export type Json =
  | string
  | number
  | boolean
  | null
  | { [key: string]: Json | undefined }
  | Json[]

export type Database = {
  // Allows to automatically instantiate createClient with right options
  // instead of createClient<Database, { PostgrestVersion: 'XX' }>(URL, KEY)
  __InternalSupabase: {
    PostgrestVersion: "14.18"
  }
  public: {
    Tables: {
      app_feedback: {
        Row: {
          body: string
          category: string
          church_id: string
          created_at: string
          id: string
          page_path: string | null
          submitted_by: string
        }
        ComputedFields: never
        Insert: {
          body: string
          category: string
          church_id?: string
          created_at?: string
          id?: string
          page_path?: string | null
          submitted_by?: string
        }
        Update: {
          body?: string
          category?: string
          church_id?: string
          created_at?: string
          id?: string
          page_path?: string | null
          submitted_by?: string
        }
        Relationships: [
          {
            foreignKeyName: "app_feedback_church_id_fkey"
            columns: ["church_id"]
            isOneToOne: false
            referencedRelation: "churches"
            referencedColumns: ["id"]
          },
        ]
      }
      app_users: {
        Row: {
          church_id: string
          created_at: string
          display_name: string
          id: string
          is_active: boolean
          person_id: string | null
        }
        ComputedFields: never
        Insert: {
          church_id?: string
          created_at?: string
          display_name: string
          id: string
          is_active?: boolean
          person_id?: string | null
        }
        Update: {
          church_id?: string
          created_at?: string
          display_name?: string
          id?: string
          is_active?: boolean
          person_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "app_users_church_id_fkey"
            columns: ["church_id"]
            isOneToOne: false
            referencedRelation: "churches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "app_users_church_id_person_id_fkey"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "people"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "app_users_church_id_person_id_fkey"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "v_engagement"
            referencedColumns: ["church_id", "person_id"]
          },
        ]
      }
      assignments: {
        Row: {
          assigned_by: string | null
          church_id: string
          church_role_id: string | null
          created_at: string
          hours: number
          id: string
          override_reason: string | null
          person_id: string
          project_id: string
          serve_date: string
          status: Database["public"]["Enums"]["assignment_status"]
          unit_id: string
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          assigned_by?: string | null
          church_id?: string
          church_role_id?: string | null
          created_at?: string
          hours?: number
          id?: string
          override_reason?: string | null
          person_id: string
          project_id: string
          serve_date: string
          status?: Database["public"]["Enums"]["assignment_status"]
          unit_id: string
          updated_at?: string
        }
        Update: {
          assigned_by?: string | null
          church_id?: string
          church_role_id?: string | null
          created_at?: string
          hours?: number
          id?: string
          override_reason?: string | null
          person_id?: string
          project_id?: string
          serve_date?: string
          status?: Database["public"]["Enums"]["assignment_status"]
          unit_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "assignments_church_id_church_role_id_fkey"
            columns: ["church_id", "church_role_id"]
            isOneToOne: false
            referencedRelation: "church_roles"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "assignments_church_id_person_id_fkey"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "people"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "assignments_church_id_person_id_fkey"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "v_engagement"
            referencedColumns: ["church_id", "person_id"]
          },
          {
            foreignKeyName: "assignments_church_id_project_id_fkey"
            columns: ["church_id", "project_id"]
            isOneToOne: false
            referencedRelation: "projects"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "assignments_church_id_unit_id_fkey"
            columns: ["church_id", "unit_id"]
            isOneToOne: false
            referencedRelation: "units"
            referencedColumns: ["church_id", "id"]
          },
        ]
      }
      assimilation_steps: {
        Row: {
          church_id: string
          done_on: string
          id: string
          person_id: string
          recorded_at: string
          recorded_by: string | null
          step: Database["public"]["Enums"]["assimilation_step"]
        }
        ComputedFields: never
        Insert: {
          church_id?: string
          done_on?: string
          id?: string
          person_id: string
          recorded_at?: string
          recorded_by?: string | null
          step: Database["public"]["Enums"]["assimilation_step"]
        }
        Update: {
          church_id?: string
          done_on?: string
          id?: string
          person_id?: string
          recorded_at?: string
          recorded_by?: string | null
          step?: Database["public"]["Enums"]["assimilation_step"]
        }
        Relationships: [
          {
            foreignKeyName: "assimilation_steps_church_id_person_id_fkey"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "people"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "assimilation_steps_church_id_person_id_fkey"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "v_engagement"
            referencedColumns: ["church_id", "person_id"]
          },
        ]
      }
      audit_log: {
        Row: {
          action: string
          actor_id: string | null
          at: string
          church_id: string | null
          detail: NonNullable<Json>
          id: number
          record_id: string | null
          table_name: string | null
        }
        ComputedFields: never
        Insert: {
          action: string
          actor_id?: string | null
          at?: string
          church_id?: string | null
          detail?: NonNullable<Json>
          id?: never
          record_id?: string | null
          table_name?: string | null
        }
        Update: {
          action?: string
          actor_id?: string | null
          at?: string
          church_id?: string | null
          detail?: NonNullable<Json>
          id?: never
          record_id?: string | null
          table_name?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "audit_log_church_id_fkey"
            columns: ["church_id"]
            isOneToOne: false
            referencedRelation: "churches"
            referencedColumns: ["id"]
          },
        ]
      }
      checkin_flags: {
        Row: {
          church_id: string
          closed_at: string | null
          closed_by: string | null
          id: string
          person_id: string
          raised_at: string
          raised_by: string | null
          source: Database["public"]["Enums"]["flag_source"]
          status: Database["public"]["Enums"]["flag_status"]
        }
        ComputedFields: never
        Insert: {
          church_id?: string
          closed_at?: string | null
          closed_by?: string | null
          id?: string
          person_id: string
          raised_at?: string
          raised_by?: string | null
          source?: Database["public"]["Enums"]["flag_source"]
          status?: Database["public"]["Enums"]["flag_status"]
        }
        Update: {
          church_id?: string
          closed_at?: string | null
          closed_by?: string | null
          id?: string
          person_id?: string
          raised_at?: string
          raised_by?: string | null
          source?: Database["public"]["Enums"]["flag_source"]
          status?: Database["public"]["Enums"]["flag_status"]
        }
        Relationships: [
          {
            foreignKeyName: "checkin_flags_church_id_person_id_fkey"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "people"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "checkin_flags_church_id_person_id_fkey"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "v_engagement"
            referencedColumns: ["church_id", "person_id"]
          },
        ]
      }
      church_roles: {
        Row: {
          church_id: string
          created_at: string
          default_key: string | null
          description: string | null
          id: string
          is_active: boolean
          is_rota_role: boolean
          name: string
          permanence: Database["public"]["Enums"]["role_permanence"]
          unit_id: string | null
        }
        ComputedFields: never
        Insert: {
          church_id?: string
          created_at?: string
          default_key?: string | null
          description?: string | null
          id?: string
          is_active?: boolean
          is_rota_role?: boolean
          name: string
          permanence?: Database["public"]["Enums"]["role_permanence"]
          unit_id?: string | null
        }
        Update: {
          church_id?: string
          created_at?: string
          default_key?: string | null
          description?: string | null
          id?: string
          is_active?: boolean
          is_rota_role?: boolean
          name?: string
          permanence?: Database["public"]["Enums"]["role_permanence"]
          unit_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "church_roles_church_id_fkey"
            columns: ["church_id"]
            isOneToOne: false
            referencedRelation: "churches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "church_roles_church_id_unit_id_fkey"
            columns: ["church_id", "unit_id"]
            isOneToOne: false
            referencedRelation: "units"
            referencedColumns: ["church_id", "id"]
          },
        ]
      }
      church_settings: {
        Row: {
          active_min_serves: number
          active_window_weeks: number
          church_id: string
          committees_max: number
          grid_finalise_dow: number
          hours_per_slot: number
          inactive_after_weeks: number
          input_reminder_days: number
          labels: NonNullable<Json>
          lead_time_large_weeks: number
          lead_time_medium_weeks: number
          lead_time_small_weeks: number
          leader_roles_max: number
          monthly_report_due_day: number
          new_volunteer_days: number
          newsletter_live: boolean
          newsletter_send_hour: number
          newsletter_test_recipients: string[]
          newsletter_update_due_day: number
          one_to_one_reminder_days: number
          projects_before_approval: number
          purpose_heads_read_pastoral: boolean
          recognition_retention_months: number
          retention_months: number
          serving_limit_per_month: number
          sundays_off_per_month: number
          unfilled_reminder_weeks: number[]
          units_before_approval: number
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          active_min_serves?: number
          active_window_weeks?: number
          church_id: string
          committees_max?: number
          grid_finalise_dow?: number
          hours_per_slot?: number
          inactive_after_weeks?: number
          input_reminder_days?: number
          labels?: NonNullable<Json>
          lead_time_large_weeks?: number
          lead_time_medium_weeks?: number
          lead_time_small_weeks?: number
          leader_roles_max?: number
          monthly_report_due_day?: number
          new_volunteer_days?: number
          newsletter_live?: boolean
          newsletter_send_hour?: number
          newsletter_test_recipients?: string[]
          newsletter_update_due_day?: number
          one_to_one_reminder_days?: number
          projects_before_approval?: number
          purpose_heads_read_pastoral?: boolean
          recognition_retention_months?: number
          retention_months?: number
          serving_limit_per_month?: number
          sundays_off_per_month?: number
          unfilled_reminder_weeks?: number[]
          units_before_approval?: number
          updated_at?: string
        }
        Update: {
          active_min_serves?: number
          active_window_weeks?: number
          church_id?: string
          committees_max?: number
          grid_finalise_dow?: number
          hours_per_slot?: number
          inactive_after_weeks?: number
          input_reminder_days?: number
          labels?: NonNullable<Json>
          lead_time_large_weeks?: number
          lead_time_medium_weeks?: number
          lead_time_small_weeks?: number
          leader_roles_max?: number
          monthly_report_due_day?: number
          new_volunteer_days?: number
          newsletter_live?: boolean
          newsletter_send_hour?: number
          newsletter_test_recipients?: string[]
          newsletter_update_due_day?: number
          one_to_one_reminder_days?: number
          projects_before_approval?: number
          purpose_heads_read_pastoral?: boolean
          recognition_retention_months?: number
          retention_months?: number
          serving_limit_per_month?: number
          sundays_off_per_month?: number
          unfilled_reminder_weeks?: number[]
          units_before_approval?: number
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "church_settings_church_id_fkey"
            columns: ["church_id"]
            isOneToOne: true
            referencedRelation: "churches"
            referencedColumns: ["id"]
          },
        ]
      }
      churches: {
        Row: {
          created_at: string
          id: string
          name: string
          slug: string
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          id?: string
          name: string
          slug: string
        }
        Update: {
          created_at?: string
          id?: string
          name?: string
          slug?: string
        }
        Relationships: []
      }
      community_support_roles: {
        Row: {
          church_id: string
          community_id: string
          created_at: string
          id: string
          person_id: string | null
          role_name: string
        }
        ComputedFields: never
        Insert: {
          church_id?: string
          community_id: string
          created_at?: string
          id?: string
          person_id?: string | null
          role_name: string
        }
        Update: {
          church_id?: string
          community_id?: string
          created_at?: string
          id?: string
          person_id?: string | null
          role_name?: string
        }
        Relationships: [
          {
            foreignKeyName: "community_support_roles_church_id_community_id_fkey"
            columns: ["church_id", "community_id"]
            isOneToOne: false
            referencedRelation: "greatness_communities"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "community_support_roles_church_id_person_id_fkey"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "people"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "community_support_roles_church_id_person_id_fkey"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "v_engagement"
            referencedColumns: ["church_id", "person_id"]
          },
        ]
      }
      community_types: {
        Row: {
          category: Database["public"]["Enums"]["community_category"]
          church_id: string
          created_at: string
          id: string
          meeting_schedule: string | null
          name: string
          objective: string | null
        }
        ComputedFields: never
        Insert: {
          category: Database["public"]["Enums"]["community_category"]
          church_id?: string
          created_at?: string
          id?: string
          meeting_schedule?: string | null
          name: string
          objective?: string | null
        }
        Update: {
          category?: Database["public"]["Enums"]["community_category"]
          church_id?: string
          created_at?: string
          id?: string
          meeting_schedule?: string | null
          name?: string
          objective?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "community_types_church_id_fkey"
            columns: ["church_id"]
            isOneToOne: false
            referencedRelation: "churches"
            referencedColumns: ["id"]
          },
        ]
      }
      core_values: {
        Row: {
          behaviour: string
          church_id: string
          created_at: string
          id: string
          is_active: boolean
          letter: string
          name: string
          sort_order: number
        }
        ComputedFields: never
        Insert: {
          behaviour: string
          church_id?: string
          created_at?: string
          id?: string
          is_active?: boolean
          letter: string
          name: string
          sort_order: number
        }
        Update: {
          behaviour?: string
          church_id?: string
          created_at?: string
          id?: string
          is_active?: boolean
          letter?: string
          name?: string
          sort_order?: number
        }
        Relationships: [
          {
            foreignKeyName: "core_values_church_id_fkey"
            columns: ["church_id"]
            isOneToOne: false
            referencedRelation: "churches"
            referencedColumns: ["id"]
          },
        ]
      }
      course_completions: {
        Row: {
          church_id: string
          completed_on: string
          course_type_id: string
          id: string
          person_id: string
          recorded_at: string
          recorded_by: string | null
        }
        ComputedFields: never
        Insert: {
          church_id?: string
          completed_on: string
          course_type_id: string
          id?: string
          person_id: string
          recorded_at?: string
          recorded_by?: string | null
        }
        Update: {
          church_id?: string
          completed_on?: string
          course_type_id?: string
          id?: string
          person_id?: string
          recorded_at?: string
          recorded_by?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "course_completions_church_id_course_type_id_fkey"
            columns: ["church_id", "course_type_id"]
            isOneToOne: false
            referencedRelation: "course_types"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "course_completions_church_id_person_id_fkey"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "people"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "course_completions_church_id_person_id_fkey"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "v_engagement"
            referencedColumns: ["church_id", "person_id"]
          },
        ]
      }
      course_types: {
        Row: {
          church_id: string
          created_at: string
          description: string | null
          id: string
          is_active: boolean
          kind: Database["public"]["Enums"]["course_kind"]
          name: string
          sort_order: number
        }
        ComputedFields: never
        Insert: {
          church_id: string
          created_at?: string
          description?: string | null
          id?: string
          is_active?: boolean
          kind?: Database["public"]["Enums"]["course_kind"]
          name: string
          sort_order: number
        }
        Update: {
          church_id?: string
          created_at?: string
          description?: string | null
          id?: string
          is_active?: boolean
          kind?: Database["public"]["Enums"]["course_kind"]
          name?: string
          sort_order?: number
        }
        Relationships: [
          {
            foreignKeyName: "course_types_church_id_fkey"
            columns: ["church_id"]
            isOneToOne: false
            referencedRelation: "churches"
            referencedColumns: ["id"]
          },
        ]
      }
      email_link_tokens: {
        Row: {
          church_id: string
          expires_at: string
          issue_id: string
          person_id: string
          purpose: Database["public"]["Enums"]["link_purpose"]
          reaction: Database["public"]["Enums"]["reaction_kind"] | null
          target_project: string | null
          token_hash: string
          used_at: string | null
        }
        ComputedFields: never
        Insert: {
          church_id?: string
          expires_at: string
          issue_id: string
          person_id: string
          purpose: Database["public"]["Enums"]["link_purpose"]
          reaction?: Database["public"]["Enums"]["reaction_kind"] | null
          target_project?: string | null
          token_hash: string
          used_at?: string | null
        }
        Update: {
          church_id?: string
          expires_at?: string
          issue_id?: string
          person_id?: string
          purpose?: Database["public"]["Enums"]["link_purpose"]
          reaction?: Database["public"]["Enums"]["reaction_kind"] | null
          target_project?: string | null
          token_hash?: string
          used_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "email_link_tokens_church_id_issue_id_fkey"
            columns: ["church_id", "issue_id"]
            isOneToOne: false
            referencedRelation: "newsletter_issues"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "email_link_tokens_church_id_person_id_fkey"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "people"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "email_link_tokens_church_id_person_id_fkey"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "v_engagement"
            referencedColumns: ["church_id", "person_id"]
          },
          {
            foreignKeyName: "email_link_tokens_church_id_target_project_fkey"
            columns: ["church_id", "target_project"]
            isOneToOne: false
            referencedRelation: "projects"
            referencedColumns: ["church_id", "id"]
          },
        ]
      }
      event_attendance: {
        Row: {
          attended_on: string
          church_id: string
          created_at: string
          id: string
          person_id: string
          project_id: string
          recorded_by: string | null
        }
        ComputedFields: never
        Insert: {
          attended_on: string
          church_id?: string
          created_at?: string
          id?: string
          person_id: string
          project_id: string
          recorded_by?: string | null
        }
        Update: {
          attended_on?: string
          church_id?: string
          created_at?: string
          id?: string
          person_id?: string
          project_id?: string
          recorded_by?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "event_attendance_church_id_fkey"
            columns: ["church_id"]
            isOneToOne: false
            referencedRelation: "churches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "event_attendance_church_id_person_id_fkey"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "people"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "event_attendance_church_id_person_id_fkey"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "v_engagement"
            referencedColumns: ["church_id", "person_id"]
          },
          {
            foreignKeyName: "event_attendance_church_id_project_id_fkey"
            columns: ["church_id", "project_id"]
            isOneToOne: false
            referencedRelation: "projects"
            referencedColumns: ["church_id", "id"]
          },
        ]
      }
      event_plan_actions: {
        Row: {
          church_id: string
          created_at: string
          description: string
          due_on: string | null
          id: string
          owner_user_id: string | null
          person_id: string | null
          project_id: string
          section_no: number
          status: Database["public"]["Enums"]["action_status"]
        }
        ComputedFields: never
        Insert: {
          church_id?: string
          created_at?: string
          description: string
          due_on?: string | null
          id?: string
          owner_user_id?: string | null
          person_id?: string | null
          project_id: string
          section_no: number
          status?: Database["public"]["Enums"]["action_status"]
        }
        Update: {
          church_id?: string
          created_at?: string
          description?: string
          due_on?: string | null
          id?: string
          owner_user_id?: string | null
          person_id?: string | null
          project_id?: string
          section_no?: number
          status?: Database["public"]["Enums"]["action_status"]
        }
        Relationships: [
          {
            foreignKeyName: "event_plan_actions_church_id_owner_user_id_fkey"
            columns: ["church_id", "owner_user_id"]
            isOneToOne: false
            referencedRelation: "app_users"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "event_plan_actions_church_id_project_id_fkey"
            columns: ["church_id", "project_id"]
            isOneToOne: false
            referencedRelation: "projects"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "event_plan_actions_person_fk"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "people"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "event_plan_actions_person_fk"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "v_engagement"
            referencedColumns: ["church_id", "person_id"]
          },
        ]
      }
      event_plans: {
        Row: {
          alignment: string | null
          assets_status: Database["public"]["Enums"]["asset_status"]
          budget_decided_at: string | null
          budget_decided_by: string | null
          budget_estimate_gbp: number | null
          budget_status: Database["public"]["Enums"]["budget_status"]
          calendar_check: Database["public"]["Enums"]["calendar_check"]
          childcare_needed: boolean
          church_id: string
          committee_members: string | null
          comms_plan_done: boolean
          comms_strategy: string | null
          complexity: Database["public"]["Enums"]["event_complexity"]
          decor: string | null
          engagement: string | null
          followup_plan: string | null
          funding: Database["public"]["Enums"]["funding_kind"] | null
          guest_journey: string | null
          has_planning_committee: boolean
          hospitality: string | null
          logistics_plan: string | null
          main_attraction: string | null
          media_plan: string | null
          money_handling_plan: string | null
          on_day_lead_person_id: string | null
          packdown_minutes: number | null
          project_id: string
          purpose_why: string | null
          qc_checklist: string | null
          required_resources: string | null
          resource_gaps: string | null
          review_accounts_done: boolean
          review_completed_at: string | null
          review_feedback: string | null
          review_impact: string | null
          review_operational: string | null
          risk_assessment_needed: boolean
          setup_minutes: number | null
          side_activities: string | null
          signup_method: string | null
          size: Database["public"]["Enums"]["event_size"]
          spiritual_outcome: string | null
          target_audience: string | null
          updated_at: string
          venue_kind: Database["public"]["Enums"]["venue_kind"] | null
          venue_name: string | null
        }
        ComputedFields: never
        Insert: {
          alignment?: string | null
          assets_status?: Database["public"]["Enums"]["asset_status"]
          budget_decided_at?: string | null
          budget_decided_by?: string | null
          budget_estimate_gbp?: number | null
          budget_status?: Database["public"]["Enums"]["budget_status"]
          calendar_check?: Database["public"]["Enums"]["calendar_check"]
          childcare_needed?: boolean
          church_id?: string
          committee_members?: string | null
          comms_plan_done?: boolean
          comms_strategy?: string | null
          complexity: Database["public"]["Enums"]["event_complexity"]
          decor?: string | null
          engagement?: string | null
          followup_plan?: string | null
          funding?: Database["public"]["Enums"]["funding_kind"] | null
          guest_journey?: string | null
          has_planning_committee?: boolean
          hospitality?: string | null
          logistics_plan?: string | null
          main_attraction?: string | null
          media_plan?: string | null
          money_handling_plan?: string | null
          on_day_lead_person_id?: string | null
          packdown_minutes?: number | null
          project_id: string
          purpose_why?: string | null
          qc_checklist?: string | null
          required_resources?: string | null
          resource_gaps?: string | null
          review_accounts_done?: boolean
          review_completed_at?: string | null
          review_feedback?: string | null
          review_impact?: string | null
          review_operational?: string | null
          risk_assessment_needed?: boolean
          setup_minutes?: number | null
          side_activities?: string | null
          signup_method?: string | null
          size: Database["public"]["Enums"]["event_size"]
          spiritual_outcome?: string | null
          target_audience?: string | null
          updated_at?: string
          venue_kind?: Database["public"]["Enums"]["venue_kind"] | null
          venue_name?: string | null
        }
        Update: {
          alignment?: string | null
          assets_status?: Database["public"]["Enums"]["asset_status"]
          budget_decided_at?: string | null
          budget_decided_by?: string | null
          budget_estimate_gbp?: number | null
          budget_status?: Database["public"]["Enums"]["budget_status"]
          calendar_check?: Database["public"]["Enums"]["calendar_check"]
          childcare_needed?: boolean
          church_id?: string
          committee_members?: string | null
          comms_plan_done?: boolean
          comms_strategy?: string | null
          complexity?: Database["public"]["Enums"]["event_complexity"]
          decor?: string | null
          engagement?: string | null
          followup_plan?: string | null
          funding?: Database["public"]["Enums"]["funding_kind"] | null
          guest_journey?: string | null
          has_planning_committee?: boolean
          hospitality?: string | null
          logistics_plan?: string | null
          main_attraction?: string | null
          media_plan?: string | null
          money_handling_plan?: string | null
          on_day_lead_person_id?: string | null
          packdown_minutes?: number | null
          project_id?: string
          purpose_why?: string | null
          qc_checklist?: string | null
          required_resources?: string | null
          resource_gaps?: string | null
          review_accounts_done?: boolean
          review_completed_at?: string | null
          review_feedback?: string | null
          review_impact?: string | null
          review_operational?: string | null
          risk_assessment_needed?: boolean
          setup_minutes?: number | null
          side_activities?: string | null
          signup_method?: string | null
          size?: Database["public"]["Enums"]["event_size"]
          spiritual_outcome?: string | null
          target_audience?: string | null
          updated_at?: string
          venue_kind?: Database["public"]["Enums"]["venue_kind"] | null
          venue_name?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "event_plans_church_id_on_day_lead_person_id_fkey"
            columns: ["church_id", "on_day_lead_person_id"]
            isOneToOne: false
            referencedRelation: "people"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "event_plans_church_id_on_day_lead_person_id_fkey"
            columns: ["church_id", "on_day_lead_person_id"]
            isOneToOne: false
            referencedRelation: "v_engagement"
            referencedColumns: ["church_id", "person_id"]
          },
          {
            foreignKeyName: "event_plans_church_id_project_id_fkey"
            columns: ["church_id", "project_id"]
            isOneToOne: false
            referencedRelation: "projects"
            referencedColumns: ["church_id", "id"]
          },
        ]
      }
      event_safeguarding: {
        Row: {
          church_id: string
          notes: string
          project_id: string
          updated_at: string
          updated_by: string | null
        }
        ComputedFields: never
        Insert: {
          church_id: string
          notes: string
          project_id: string
          updated_at?: string
          updated_by?: string | null
        }
        Update: {
          church_id?: string
          notes?: string
          project_id?: string
          updated_at?: string
          updated_by?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "event_safeguarding_church_id_project_id_fkey"
            columns: ["church_id", "project_id"]
            isOneToOne: false
            referencedRelation: "projects"
            referencedColumns: ["church_id", "id"]
          },
        ]
      }
      goal_progress: {
        Row: {
          church_id: string
          goal_id: string
          id: string
          note: string | null
          quarter: string
          recorded_by: string | null
          updated_at: string
          value: number
        }
        ComputedFields: never
        Insert: {
          church_id?: string
          goal_id: string
          id?: string
          note?: string | null
          quarter: string
          recorded_by?: string | null
          updated_at?: string
          value: number
        }
        Update: {
          church_id?: string
          goal_id?: string
          id?: string
          note?: string | null
          quarter?: string
          recorded_by?: string | null
          updated_at?: string
          value?: number
        }
        Relationships: [
          {
            foreignKeyName: "goal_progress_church_id_fkey"
            columns: ["church_id"]
            isOneToOne: false
            referencedRelation: "churches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "goal_progress_church_id_goal_id_fkey"
            columns: ["church_id", "goal_id"]
            isOneToOne: false
            referencedRelation: "goals"
            referencedColumns: ["church_id", "id"]
          },
        ]
      }
      goal_supports: {
        Row: {
          church_goal_id: string
          church_id: string
          team_goal_id: string
        }
        ComputedFields: never
        Insert: {
          church_goal_id: string
          church_id?: string
          team_goal_id: string
        }
        Update: {
          church_goal_id?: string
          church_id?: string
          team_goal_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "goal_supports_church_id_church_goal_id_fkey"
            columns: ["church_id", "church_goal_id"]
            isOneToOne: false
            referencedRelation: "goals"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "goal_supports_church_id_fkey"
            columns: ["church_id"]
            isOneToOne: false
            referencedRelation: "churches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "goal_supports_church_id_team_goal_id_fkey"
            columns: ["church_id", "team_goal_id"]
            isOneToOne: false
            referencedRelation: "goals"
            referencedColumns: ["church_id", "id"]
          },
        ]
      }
      goals: {
        Row: {
          approved_at: string | null
          approved_by: string | null
          baseline: number | null
          church_id: string
          created_at: string
          created_by: string | null
          decision_note: string | null
          focus_area: Database["public"]["Enums"]["focus_area"]
          goal_year: number
          id: string
          measure: string | null
          statement: string
          status: Database["public"]["Enums"]["goal_status"]
          target: number | null
          unit_id: string | null
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          approved_at?: string | null
          approved_by?: string | null
          baseline?: number | null
          church_id?: string
          created_at?: string
          created_by?: string | null
          decision_note?: string | null
          focus_area: Database["public"]["Enums"]["focus_area"]
          goal_year: number
          id?: string
          measure?: string | null
          statement: string
          status?: Database["public"]["Enums"]["goal_status"]
          target?: number | null
          unit_id?: string | null
          updated_at?: string
        }
        Update: {
          approved_at?: string | null
          approved_by?: string | null
          baseline?: number | null
          church_id?: string
          created_at?: string
          created_by?: string | null
          decision_note?: string | null
          focus_area?: Database["public"]["Enums"]["focus_area"]
          goal_year?: number
          id?: string
          measure?: string | null
          statement?: string
          status?: Database["public"]["Enums"]["goal_status"]
          target?: number | null
          unit_id?: string | null
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "goals_church_id_fkey"
            columns: ["church_id"]
            isOneToOne: false
            referencedRelation: "churches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "goals_church_id_unit_id_fkey"
            columns: ["church_id", "unit_id"]
            isOneToOne: false
            referencedRelation: "units"
            referencedColumns: ["church_id", "id"]
          },
        ]
      }
      greatness_communities: {
        Row: {
          church_id: string
          created_at: string
          id: string
          is_active: boolean
          name: string
          type_id: string
        }
        ComputedFields: never
        Insert: {
          church_id?: string
          created_at?: string
          id?: string
          is_active?: boolean
          name: string
          type_id: string
        }
        Update: {
          church_id?: string
          created_at?: string
          id?: string
          is_active?: boolean
          name?: string
          type_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "greatness_communities_church_id_fkey"
            columns: ["church_id"]
            isOneToOne: false
            referencedRelation: "churches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "greatness_communities_church_id_type_id_fkey"
            columns: ["church_id", "type_id"]
            isOneToOne: false
            referencedRelation: "community_types"
            referencedColumns: ["church_id", "id"]
          },
        ]
      }
      holidays: {
        Row: {
          church_id: string
          created_at: string
          ends_on: string
          id: string
          person_id: string
          starts_on: string
        }
        ComputedFields: never
        Insert: {
          church_id?: string
          created_at?: string
          ends_on: string
          id?: string
          person_id: string
          starts_on: string
        }
        Update: {
          church_id?: string
          created_at?: string
          ends_on?: string
          id?: string
          person_id?: string
          starts_on?: string
        }
        Relationships: [
          {
            foreignKeyName: "holidays_church_id_person_id_fkey"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "people"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "holidays_church_id_person_id_fkey"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "v_engagement"
            referencedColumns: ["church_id", "person_id"]
          },
        ]
      }
      kyc_invitations: {
        Row: {
          channels: string[]
          church_id: string
          created_at: string
          created_by: string
          error_detail: string | null
          id: string
          invitee_email: string | null
          invitee_name: string
          invitee_phone: string | null
          person_id: string | null
          project_id: string
          sent_at: string | null
          status: string
        }
        ComputedFields: never
        Insert: {
          channels: string[]
          church_id?: string
          created_at?: string
          created_by?: string
          error_detail?: string | null
          id?: string
          invitee_email?: string | null
          invitee_name: string
          invitee_phone?: string | null
          person_id?: string | null
          project_id: string
          sent_at?: string | null
          status?: string
        }
        Update: {
          channels?: string[]
          church_id?: string
          created_at?: string
          created_by?: string
          error_detail?: string | null
          id?: string
          invitee_email?: string | null
          invitee_name?: string
          invitee_phone?: string | null
          person_id?: string | null
          project_id?: string
          sent_at?: string | null
          status?: string
        }
        Relationships: [
          {
            foreignKeyName: "kyc_invitations_church_id_fkey"
            columns: ["church_id"]
            isOneToOne: false
            referencedRelation: "churches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "kyc_invitations_church_id_project_id_fkey"
            columns: ["church_id", "project_id"]
            isOneToOne: false
            referencedRelation: "projects"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "kyc_invitations_person_id_fkey"
            columns: ["person_id"]
            isOneToOne: false
            referencedRelation: "people"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "kyc_invitations_person_id_fkey"
            columns: ["person_id"]
            isOneToOne: false
            referencedRelation: "v_engagement"
            referencedColumns: ["person_id"]
          },
        ]
      }
      leadership_notices: {
        Row: {
          account_change: boolean
          change: Database["public"]["Enums"]["leadership_change"]
          changed_by: string | null
          church_id: string
          created_at: string
          emailed_at: string | null
          id: string
          person_name: string | null
          place_name: string | null
          purpose_id: string | null
          role: Database["public"]["Enums"]["app_role"]
          seen_at: string | null
          seen_by: string | null
          unit_id: string | null
          user_id: string
        }
        ComputedFields: never
        Insert: {
          account_change?: boolean
          change: Database["public"]["Enums"]["leadership_change"]
          changed_by?: string | null
          church_id: string
          created_at?: string
          emailed_at?: string | null
          id?: string
          person_name?: string | null
          place_name?: string | null
          purpose_id?: string | null
          role: Database["public"]["Enums"]["app_role"]
          seen_at?: string | null
          seen_by?: string | null
          unit_id?: string | null
          user_id: string
        }
        Update: {
          account_change?: boolean
          change?: Database["public"]["Enums"]["leadership_change"]
          changed_by?: string | null
          church_id?: string
          created_at?: string
          emailed_at?: string | null
          id?: string
          person_name?: string | null
          place_name?: string | null
          purpose_id?: string | null
          role?: Database["public"]["Enums"]["app_role"]
          seen_at?: string | null
          seen_by?: string | null
          unit_id?: string | null
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "leadership_notices_church_id_fkey"
            columns: ["church_id"]
            isOneToOne: false
            referencedRelation: "churches"
            referencedColumns: ["id"]
          },
        ]
      }
      leadership_stage_changes: {
        Row: {
          changed_at: string
          changed_by: string | null
          changed_on: string
          church_id: string
          from_stage_id: string | null
          id: string
          membership_id: string
          person_id: string
          to_stage_id: string | null
          unit_id: string
        }
        ComputedFields: never
        Insert: {
          changed_at?: string
          changed_by?: string | null
          changed_on?: string
          church_id?: string
          from_stage_id?: string | null
          id?: string
          membership_id: string
          person_id: string
          to_stage_id?: string | null
          unit_id: string
        }
        Update: {
          changed_at?: string
          changed_by?: string | null
          changed_on?: string
          church_id?: string
          from_stage_id?: string | null
          id?: string
          membership_id?: string
          person_id?: string
          to_stage_id?: string | null
          unit_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "leadership_stage_changes_church_id_fkey"
            columns: ["church_id"]
            isOneToOne: false
            referencedRelation: "churches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "leadership_stage_changes_church_id_from_stage_id_fkey"
            columns: ["church_id", "from_stage_id"]
            isOneToOne: false
            referencedRelation: "leadership_stages"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "leadership_stage_changes_church_id_membership_id_fkey"
            columns: ["church_id", "membership_id"]
            isOneToOne: false
            referencedRelation: "unit_memberships"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "leadership_stage_changes_church_id_person_id_fkey"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "people"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "leadership_stage_changes_church_id_person_id_fkey"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "v_engagement"
            referencedColumns: ["church_id", "person_id"]
          },
          {
            foreignKeyName: "leadership_stage_changes_church_id_to_stage_id_fkey"
            columns: ["church_id", "to_stage_id"]
            isOneToOne: false
            referencedRelation: "leadership_stages"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "leadership_stage_changes_church_id_unit_id_fkey"
            columns: ["church_id", "unit_id"]
            isOneToOne: false
            referencedRelation: "units"
            referencedColumns: ["church_id", "id"]
          },
        ]
      }
      leadership_stages: {
        Row: {
          advance_criteria: string | null
          church_id: string
          created_at: string
          description: string | null
          id: string
          name: string
          sort_order: number
        }
        ComputedFields: never
        Insert: {
          advance_criteria?: string | null
          church_id?: string
          created_at?: string
          description?: string | null
          id?: string
          name: string
          sort_order: number
        }
        Update: {
          advance_criteria?: string | null
          church_id?: string
          created_at?: string
          description?: string | null
          id?: string
          name?: string
          sort_order?: number
        }
        Relationships: [
          {
            foreignKeyName: "leadership_stages_church_id_fkey"
            columns: ["church_id"]
            isOneToOne: false
            referencedRelation: "churches"
            referencedColumns: ["id"]
          },
        ]
      }
      member_mentors: {
        Row: {
          church_id: string
          created_at: string
          ended_on: string | null
          id: string
          kind: Database["public"]["Enums"]["mentor_kind"]
          mentor_person_id: string
          person_id: string
          set_by: string | null
          started_on: string
        }
        ComputedFields: never
        Insert: {
          church_id?: string
          created_at?: string
          ended_on?: string | null
          id?: string
          kind: Database["public"]["Enums"]["mentor_kind"]
          mentor_person_id: string
          person_id: string
          set_by?: string | null
          started_on?: string
        }
        Update: {
          church_id?: string
          created_at?: string
          ended_on?: string | null
          id?: string
          kind?: Database["public"]["Enums"]["mentor_kind"]
          mentor_person_id?: string
          person_id?: string
          set_by?: string | null
          started_on?: string
        }
        Relationships: [
          {
            foreignKeyName: "member_mentors_church_id_mentor_person_id_fkey"
            columns: ["church_id", "mentor_person_id"]
            isOneToOne: false
            referencedRelation: "people"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "member_mentors_church_id_mentor_person_id_fkey"
            columns: ["church_id", "mentor_person_id"]
            isOneToOne: false
            referencedRelation: "v_engagement"
            referencedColumns: ["church_id", "person_id"]
          },
          {
            foreignKeyName: "member_mentors_church_id_person_id_fkey"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "people"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "member_mentors_church_id_person_id_fkey"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "v_engagement"
            referencedColumns: ["church_id", "person_id"]
          },
        ]
      }
      monthly_reports: {
        Row: {
          church_id: string
          commentary: string | null
          id: string
          report_month: string
          status: Database["public"]["Enums"]["report_status"]
          submitted_at: string | null
          submitted_by: string | null
          updated_at: string
          water_baptism_services: number
        }
        ComputedFields: never
        Insert: {
          church_id?: string
          commentary?: string | null
          id?: string
          report_month: string
          status?: Database["public"]["Enums"]["report_status"]
          submitted_at?: string | null
          submitted_by?: string | null
          updated_at?: string
          water_baptism_services?: number
        }
        Update: {
          church_id?: string
          commentary?: string | null
          id?: string
          report_month?: string
          status?: Database["public"]["Enums"]["report_status"]
          submitted_at?: string | null
          submitted_by?: string | null
          updated_at?: string
          water_baptism_services?: number
        }
        Relationships: [
          {
            foreignKeyName: "monthly_reports_church_id_fkey"
            columns: ["church_id"]
            isOneToOne: false
            referencedRelation: "churches"
            referencedColumns: ["id"]
          },
        ]
      }
      newsletter_deliveries: {
        Row: {
          church_id: string
          id: number
          issue_id: string
          person_id: string | null
          provider_id: string | null
          sent_at: string
          test_address: string | null
        }
        ComputedFields: never
        Insert: {
          church_id: string
          id?: never
          issue_id: string
          person_id?: string | null
          provider_id?: string | null
          sent_at?: string
          test_address?: string | null
        }
        Update: {
          church_id?: string
          id?: never
          issue_id?: string
          person_id?: string | null
          provider_id?: string | null
          sent_at?: string
          test_address?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "newsletter_deliveries_church_id_issue_id_fkey"
            columns: ["church_id", "issue_id"]
            isOneToOne: false
            referencedRelation: "newsletter_issues"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "newsletter_deliveries_church_id_person_id_fkey"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "people"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "newsletter_deliveries_church_id_person_id_fkey"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "v_engagement"
            referencedColumns: ["church_id", "person_id"]
          },
        ]
      }
      newsletter_issues: {
        Row: {
          approved_version: string | null
          church_id: string
          coordinator_approved_at: string | null
          coordinator_approved_by: string | null
          excluded: string[]
          headline: string | null
          id: string
          issue_month: string
          pastor_approved_at: string | null
          pastor_approved_by: string | null
          pastor_name: string | null
          pastor_word: string | null
          project_id: string
          send_attempts: number
          send_error: string | null
          send_live: boolean | null
          send_now_at: string | null
          send_on: string | null
          send_started_at: string | null
          sent_as_test: boolean
          sent_at: string | null
          standfirst: string | null
          status: Database["public"]["Enums"]["issue_status"]
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          approved_version?: string | null
          church_id?: string
          coordinator_approved_at?: string | null
          coordinator_approved_by?: string | null
          excluded?: string[]
          headline?: string | null
          id?: string
          issue_month: string
          pastor_approved_at?: string | null
          pastor_approved_by?: string | null
          pastor_name?: string | null
          pastor_word?: string | null
          project_id: string
          send_attempts?: number
          send_error?: string | null
          send_live?: boolean | null
          send_now_at?: string | null
          send_on?: string | null
          send_started_at?: string | null
          sent_as_test?: boolean
          sent_at?: string | null
          standfirst?: string | null
          status?: Database["public"]["Enums"]["issue_status"]
          updated_at?: string
        }
        Update: {
          approved_version?: string | null
          church_id?: string
          coordinator_approved_at?: string | null
          coordinator_approved_by?: string | null
          excluded?: string[]
          headline?: string | null
          id?: string
          issue_month?: string
          pastor_approved_at?: string | null
          pastor_approved_by?: string | null
          pastor_name?: string | null
          pastor_word?: string | null
          project_id?: string
          send_attempts?: number
          send_error?: string | null
          send_live?: boolean | null
          send_now_at?: string | null
          send_on?: string | null
          send_started_at?: string | null
          sent_as_test?: boolean
          sent_at?: string | null
          standfirst?: string | null
          status?: Database["public"]["Enums"]["issue_status"]
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "newsletter_issues_church_id_project_id_fkey"
            columns: ["church_id", "project_id"]
            isOneToOne: false
            referencedRelation: "projects"
            referencedColumns: ["church_id", "id"]
          },
        ]
      }
      newsletter_items: {
        Row: {
          agreement_ticked: boolean
          body: string
          church_id: string
          created_at: string
          created_by: string | null
          id: string
          issue_id: string
          kind: Database["public"]["Enums"]["newsletter_item_kind"]
          names_a_person: boolean
          position: number
          source_project_id: string | null
          title: string | null
        }
        ComputedFields: never
        Insert: {
          agreement_ticked?: boolean
          body: string
          church_id?: string
          created_at?: string
          created_by?: string | null
          id?: string
          issue_id: string
          kind: Database["public"]["Enums"]["newsletter_item_kind"]
          names_a_person?: boolean
          position?: number
          source_project_id?: string | null
          title?: string | null
        }
        Update: {
          agreement_ticked?: boolean
          body?: string
          church_id?: string
          created_at?: string
          created_by?: string | null
          id?: string
          issue_id?: string
          kind?: Database["public"]["Enums"]["newsletter_item_kind"]
          names_a_person?: boolean
          position?: number
          source_project_id?: string | null
          title?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "newsletter_items_church_id_issue_id_fkey"
            columns: ["church_id", "issue_id"]
            isOneToOne: false
            referencedRelation: "newsletter_issues"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "newsletter_items_church_id_source_project_id_fkey"
            columns: ["church_id", "source_project_id"]
            isOneToOne: false
            referencedRelation: "projects"
            referencedColumns: ["church_id", "id"]
          },
        ]
      }
      newsletter_reactions: {
        Row: {
          church_id: string
          created_at: string
          issue_id: string
          person_id: string
          reaction: Database["public"]["Enums"]["reaction_kind"]
        }
        ComputedFields: never
        Insert: {
          church_id?: string
          created_at?: string
          issue_id: string
          person_id: string
          reaction: Database["public"]["Enums"]["reaction_kind"]
        }
        Update: {
          church_id?: string
          created_at?: string
          issue_id?: string
          person_id?: string
          reaction?: Database["public"]["Enums"]["reaction_kind"]
        }
        Relationships: [
          {
            foreignKeyName: "newsletter_reactions_church_id_issue_id_fkey"
            columns: ["church_id", "issue_id"]
            isOneToOne: false
            referencedRelation: "newsletter_issues"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "newsletter_reactions_church_id_person_id_fkey"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "people"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "newsletter_reactions_church_id_person_id_fkey"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "v_engagement"
            referencedColumns: ["church_id", "person_id"]
          },
        ]
      }
      newsletter_rsvps: {
        Row: {
          church_id: string
          created_at: string
          issue_id: string | null
          person_id: string
          project_id: string
        }
        ComputedFields: never
        Insert: {
          church_id?: string
          created_at?: string
          issue_id?: string | null
          person_id: string
          project_id: string
        }
        Update: {
          church_id?: string
          created_at?: string
          issue_id?: string | null
          person_id?: string
          project_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "newsletter_rsvps_church_id_issue_id_fkey"
            columns: ["church_id", "issue_id"]
            isOneToOne: false
            referencedRelation: "newsletter_issues"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "newsletter_rsvps_church_id_person_id_fkey"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "people"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "newsletter_rsvps_church_id_person_id_fkey"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "v_engagement"
            referencedColumns: ["church_id", "person_id"]
          },
          {
            foreignKeyName: "newsletter_rsvps_church_id_project_id_fkey"
            columns: ["church_id", "project_id"]
            isOneToOne: false
            referencedRelation: "projects"
            referencedColumns: ["church_id", "id"]
          },
        ]
      }
      newsletter_snapshots: {
        Row: {
          church_id: string
          content: NonNullable<Json>
          issue_id: string
          taken_at: string
          taken_by: string | null
        }
        ComputedFields: never
        Insert: {
          church_id: string
          content: NonNullable<Json>
          issue_id: string
          taken_at?: string
          taken_by?: string | null
        }
        Update: {
          church_id?: string
          content?: NonNullable<Json>
          issue_id?: string
          taken_at?: string
          taken_by?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "newsletter_snapshots_church_id_issue_id_fkey"
            columns: ["church_id", "issue_id"]
            isOneToOne: false
            referencedRelation: "newsletter_issues"
            referencedColumns: ["church_id", "id"]
          },
        ]
      }
      one_to_one_answers: {
        Row: {
          answer: string
          church_id: string
          created_at: string
          id: string
          one_to_one_id: string
          prompt_id: string
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          answer: string
          church_id?: string
          created_at?: string
          id?: string
          one_to_one_id: string
          prompt_id: string
          updated_at?: string
        }
        Update: {
          answer?: string
          church_id?: string
          created_at?: string
          id?: string
          one_to_one_id?: string
          prompt_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "one_to_one_answers_church_id_prompt_id_fkey"
            columns: ["church_id", "prompt_id"]
            isOneToOne: false
            referencedRelation: "one_to_one_prompts"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "one_to_one_answers_one_to_one_id_fkey"
            columns: ["one_to_one_id"]
            isOneToOne: false
            referencedRelation: "one_to_ones"
            referencedColumns: ["id"]
          },
        ]
      }
      one_to_one_prompts: {
        Row: {
          church_id: string
          created_at: string
          created_by: string | null
          ends_on: string
          id: string
          is_active: boolean
          question: string
          starts_on: string
        }
        ComputedFields: never
        Insert: {
          church_id?: string
          created_at?: string
          created_by?: string | null
          ends_on: string
          id?: string
          is_active?: boolean
          question: string
          starts_on: string
        }
        Update: {
          church_id?: string
          created_at?: string
          created_by?: string | null
          ends_on?: string
          id?: string
          is_active?: boolean
          question?: string
          starts_on?: string
        }
        Relationships: [
          {
            foreignKeyName: "one_to_one_prompts_church_id_fkey"
            columns: ["church_id"]
            isOneToOne: false
            referencedRelation: "churches"
            referencedColumns: ["id"]
          },
        ]
      }
      one_to_one_walk: {
        Row: {
          church_id: string
          notes: string
          one_to_one_id: string
          updated_at: string
          updated_by: string | null
        }
        ComputedFields: never
        Insert: {
          church_id: string
          notes: string
          one_to_one_id: string
          updated_at?: string
          updated_by?: string | null
        }
        Update: {
          church_id?: string
          notes?: string
          one_to_one_id?: string
          updated_at?: string
          updated_by?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "one_to_one_walk_church_id_fkey"
            columns: ["church_id"]
            isOneToOne: false
            referencedRelation: "churches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "one_to_one_walk_one_to_one_id_fkey"
            columns: ["one_to_one_id"]
            isOneToOne: true
            referencedRelation: "one_to_ones"
            referencedColumns: ["id"]
          },
        ]
      }
      one_to_ones: {
        Row: {
          church_id: string
          competence: string | null
          created_at: string
          development_goal: string | null
          feeling: Database["public"]["Enums"]["serving_feeling"]
          growth_area: Database["public"]["Enums"]["focus_area"] | null
          growth_step: string | null
          held_on: string
          id: string
          last_step: Database["public"]["Enums"]["growth_progress"] | null
          lead_user_id: string
          notes: string | null
          person_id: string
          quarter_start: string
          sense_of_family: string | null
          support_needed: Database["public"]["Enums"]["support_need"]
          unit_id: string
          updated_at: string
          value_lived_id: string | null
          value_lived_note: string | null
          value_to_grow_id: string | null
          value_to_grow_note: string | null
        }
        ComputedFields: never
        Insert: {
          church_id?: string
          competence?: string | null
          created_at?: string
          development_goal?: string | null
          feeling: Database["public"]["Enums"]["serving_feeling"]
          growth_area?: Database["public"]["Enums"]["focus_area"] | null
          growth_step?: string | null
          held_on: string
          id?: string
          last_step?: Database["public"]["Enums"]["growth_progress"] | null
          lead_user_id?: string
          notes?: string | null
          person_id: string
          quarter_start: string
          sense_of_family?: string | null
          support_needed?: Database["public"]["Enums"]["support_need"]
          unit_id: string
          updated_at?: string
          value_lived_id?: string | null
          value_lived_note?: string | null
          value_to_grow_id?: string | null
          value_to_grow_note?: string | null
        }
        Update: {
          church_id?: string
          competence?: string | null
          created_at?: string
          development_goal?: string | null
          feeling?: Database["public"]["Enums"]["serving_feeling"]
          growth_area?: Database["public"]["Enums"]["focus_area"] | null
          growth_step?: string | null
          held_on?: string
          id?: string
          last_step?: Database["public"]["Enums"]["growth_progress"] | null
          lead_user_id?: string
          notes?: string | null
          person_id?: string
          quarter_start?: string
          sense_of_family?: string | null
          support_needed?: Database["public"]["Enums"]["support_need"]
          unit_id?: string
          updated_at?: string
          value_lived_id?: string | null
          value_lived_note?: string | null
          value_to_grow_id?: string | null
          value_to_grow_note?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "one_to_ones_church_id_lead_user_id_fkey"
            columns: ["church_id", "lead_user_id"]
            isOneToOne: false
            referencedRelation: "app_users"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "one_to_ones_church_id_person_id_fkey"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "people"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "one_to_ones_church_id_person_id_fkey"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "v_engagement"
            referencedColumns: ["church_id", "person_id"]
          },
          {
            foreignKeyName: "one_to_ones_church_id_unit_id_fkey"
            columns: ["church_id", "unit_id"]
            isOneToOne: false
            referencedRelation: "units"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "one_to_ones_church_id_value_lived_id_fkey"
            columns: ["church_id", "value_lived_id"]
            isOneToOne: false
            referencedRelation: "core_values"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "one_to_ones_church_id_value_to_grow_id_fkey"
            columns: ["church_id", "value_to_grow_id"]
            isOneToOne: false
            referencedRelation: "core_values"
            referencedColumns: ["church_id", "id"]
          },
        ]
      }
      pastoral_notes: {
        Row: {
          author_id: string
          church_id: string
          created_at: string
          follow_up_on: string | null
          id: string
          note: string
          person_id: string
        }
        ComputedFields: never
        Insert: {
          author_id?: string
          church_id?: string
          created_at?: string
          follow_up_on?: string | null
          id?: string
          note: string
          person_id: string
        }
        Update: {
          author_id?: string
          church_id?: string
          created_at?: string
          follow_up_on?: string | null
          id?: string
          note?: string
          person_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "pastoral_notes_church_id_person_id_fkey"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "people"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "pastoral_notes_church_id_person_id_fkey"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "v_engagement"
            referencedColumns: ["church_id", "person_id"]
          },
        ]
      }
      pathway_stages: {
        Row: {
          church_id: string
          created_at: string
          description: string | null
          id: string
          is_active: boolean
          marker: string | null
          name: string
          stage_no: number
        }
        ComputedFields: never
        Insert: {
          church_id?: string
          created_at?: string
          description?: string | null
          id?: string
          is_active?: boolean
          marker?: string | null
          name: string
          stage_no: number
        }
        Update: {
          church_id?: string
          created_at?: string
          description?: string | null
          id?: string
          is_active?: boolean
          marker?: string | null
          name?: string
          stage_no?: number
        }
        Relationships: [
          {
            foreignKeyName: "pathway_stages_church_id_fkey"
            columns: ["church_id"]
            isOneToOne: false
            referencedRelation: "churches"
            referencedColumns: ["id"]
          },
        ]
      }
      people: {
        Row: {
          anniversary_day: number | null
          anniversary_month: number | null
          anonymised_at: string | null
          area: string | null
          available_hours_month: number | null
          birth_day: number | null
          birth_month: number | null
          celebration_opt_in: boolean
          church_id: string
          consent_at: string | null
          consent_notice_version: string | null
          created_at: string
          created_by: string | null
          date_joined: string
          date_left: string | null
          email: string | null
          first_name: string
          greatness_community_id: string | null
          id: string
          marital_status: Database["public"]["Enums"]["marital_status"] | null
          newsletter_subscribed: boolean
          other_emails: string[]
          other_names: string | null
          phones: string[]
          preferred_times: string[]
          status: Database["public"]["Enums"]["person_status"]
          surname: string
          teci_stage_id: string | null
          teci_verified_at: string | null
          teci_verified_by: string | null
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          anniversary_day?: number | null
          anniversary_month?: number | null
          anonymised_at?: string | null
          area?: string | null
          available_hours_month?: number | null
          birth_day?: number | null
          birth_month?: number | null
          celebration_opt_in?: boolean
          church_id?: string
          consent_at?: string | null
          consent_notice_version?: string | null
          created_at?: string
          created_by?: string | null
          date_joined?: string
          date_left?: string | null
          email?: string | null
          first_name: string
          greatness_community_id?: string | null
          id?: string
          marital_status?: Database["public"]["Enums"]["marital_status"] | null
          newsletter_subscribed?: boolean
          other_emails?: string[]
          other_names?: string | null
          phones?: string[]
          preferred_times?: string[]
          status?: Database["public"]["Enums"]["person_status"]
          surname: string
          teci_stage_id?: string | null
          teci_verified_at?: string | null
          teci_verified_by?: string | null
          updated_at?: string
        }
        Update: {
          anniversary_day?: number | null
          anniversary_month?: number | null
          anonymised_at?: string | null
          area?: string | null
          available_hours_month?: number | null
          birth_day?: number | null
          birth_month?: number | null
          celebration_opt_in?: boolean
          church_id?: string
          consent_at?: string | null
          consent_notice_version?: string | null
          created_at?: string
          created_by?: string | null
          date_joined?: string
          date_left?: string | null
          email?: string | null
          first_name?: string
          greatness_community_id?: string | null
          id?: string
          marital_status?: Database["public"]["Enums"]["marital_status"] | null
          newsletter_subscribed?: boolean
          other_emails?: string[]
          other_names?: string | null
          phones?: string[]
          preferred_times?: string[]
          status?: Database["public"]["Enums"]["person_status"]
          surname?: string
          teci_stage_id?: string | null
          teci_verified_at?: string | null
          teci_verified_by?: string | null
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "people_church_id_fkey"
            columns: ["church_id"]
            isOneToOne: false
            referencedRelation: "churches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "people_church_id_greatness_community_id_fkey"
            columns: ["church_id", "greatness_community_id"]
            isOneToOne: false
            referencedRelation: "greatness_communities"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "people_church_id_teci_stage_id_fkey"
            columns: ["church_id", "teci_stage_id"]
            isOneToOne: false
            referencedRelation: "teci_stages"
            referencedColumns: ["church_id", "id"]
          },
        ]
      }
      person_faith: {
        Row: {
          church_id: string
          holy_spirit_baptism: boolean
          holy_spirit_baptism_date: string | null
          person_id: string
          salvation_date: string | null
          speaks_in_tongues: boolean
          speaks_in_tongues_date: string | null
          updated_at: string
          updated_by: string | null
          water_baptism: boolean
          water_baptism_date: string | null
        }
        ComputedFields: never
        Insert: {
          church_id?: string
          holy_spirit_baptism?: boolean
          holy_spirit_baptism_date?: string | null
          person_id: string
          salvation_date?: string | null
          speaks_in_tongues?: boolean
          speaks_in_tongues_date?: string | null
          updated_at?: string
          updated_by?: string | null
          water_baptism?: boolean
          water_baptism_date?: string | null
        }
        Update: {
          church_id?: string
          holy_spirit_baptism?: boolean
          holy_spirit_baptism_date?: string | null
          person_id?: string
          salvation_date?: string | null
          speaks_in_tongues?: boolean
          speaks_in_tongues_date?: string | null
          updated_at?: string
          updated_by?: string | null
          water_baptism?: boolean
          water_baptism_date?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "person_faith_church_id_person_id_fkey"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "people"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "person_faith_church_id_person_id_fkey"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "v_engagement"
            referencedColumns: ["church_id", "person_id"]
          },
        ]
      }
      person_pathway: {
        Row: {
          church_id: string
          id: string
          person_id: string
          reached_on: string
          recorded_at: string
          recorded_by: string | null
          stage_id: string
        }
        ComputedFields: never
        Insert: {
          church_id: string
          id?: string
          person_id: string
          reached_on: string
          recorded_at?: string
          recorded_by?: string | null
          stage_id: string
        }
        Update: {
          church_id?: string
          id?: string
          person_id?: string
          reached_on?: string
          recorded_at?: string
          recorded_by?: string | null
          stage_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "person_pathway_church_id_fkey"
            columns: ["church_id"]
            isOneToOne: false
            referencedRelation: "churches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "person_pathway_church_id_person_id_fkey"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "people"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "person_pathway_church_id_person_id_fkey"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "v_engagement"
            referencedColumns: ["church_id", "person_id"]
          },
          {
            foreignKeyName: "person_pathway_church_id_stage_id_fkey"
            columns: ["church_id", "stage_id"]
            isOneToOne: false
            referencedRelation: "pathway_stages"
            referencedColumns: ["church_id", "id"]
          },
        ]
      }
      programme_reports: {
        Row: {
          area: Database["public"]["Enums"]["programme_area"]
          church_id: string
          commentary: string | null
          computed_figures: Json | null
          ever_submitted: boolean
          figures: NonNullable<Json>
          id: string
          report_month: string
          status: Database["public"]["Enums"]["report_status"]
          submitted_at: string | null
          submitted_by: string | null
          unit_id: string
          updated_at: string
          updated_by: string | null
        }
        ComputedFields: never
        Insert: {
          area: Database["public"]["Enums"]["programme_area"]
          church_id?: string
          commentary?: string | null
          computed_figures?: Json | null
          ever_submitted?: boolean
          figures?: NonNullable<Json>
          id?: string
          report_month: string
          status?: Database["public"]["Enums"]["report_status"]
          submitted_at?: string | null
          submitted_by?: string | null
          unit_id: string
          updated_at?: string
          updated_by?: string | null
        }
        Update: {
          area?: Database["public"]["Enums"]["programme_area"]
          church_id?: string
          commentary?: string | null
          computed_figures?: Json | null
          ever_submitted?: boolean
          figures?: NonNullable<Json>
          id?: string
          report_month?: string
          status?: Database["public"]["Enums"]["report_status"]
          submitted_at?: string | null
          submitted_by?: string | null
          unit_id?: string
          updated_at?: string
          updated_by?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "programme_reports_church_id_fkey"
            columns: ["church_id"]
            isOneToOne: false
            referencedRelation: "churches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "programme_reports_church_id_unit_id_fkey"
            columns: ["church_id", "unit_id"]
            isOneToOne: false
            referencedRelation: "units"
            referencedColumns: ["church_id", "id"]
          },
        ]
      }
      project_committee_members: {
        Row: {
          added_by: string | null
          church_id: string
          created_at: string
          id: string
          person_id: string
          project_id: string
          role: string | null
        }
        ComputedFields: never
        Insert: {
          added_by?: string | null
          church_id?: string
          created_at?: string
          id?: string
          person_id: string
          project_id: string
          role?: string | null
        }
        Update: {
          added_by?: string | null
          church_id?: string
          created_at?: string
          id?: string
          person_id?: string
          project_id?: string
          role?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "project_committee_members_church_id_fkey"
            columns: ["church_id"]
            isOneToOne: false
            referencedRelation: "churches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "project_committee_members_church_id_person_id_fkey"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "people"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "project_committee_members_church_id_person_id_fkey"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "v_engagement"
            referencedColumns: ["church_id", "person_id"]
          },
          {
            foreignKeyName: "project_committee_members_church_id_project_id_fkey"
            columns: ["church_id", "project_id"]
            isOneToOne: false
            referencedRelation: "projects"
            referencedColumns: ["church_id", "id"]
          },
        ]
      }
      project_focus: {
        Row: {
          area: Database["public"]["Enums"]["focus_area"]
          church_id: string
          id: string
          intended_outcome: string
          is_primary: boolean
          project_id: string
          target_count: number | null
          updated_at: string
          updated_by: string | null
        }
        ComputedFields: never
        Insert: {
          area: Database["public"]["Enums"]["focus_area"]
          church_id?: string
          id?: string
          intended_outcome: string
          is_primary?: boolean
          project_id: string
          target_count?: number | null
          updated_at?: string
          updated_by?: string | null
        }
        Update: {
          area?: Database["public"]["Enums"]["focus_area"]
          church_id?: string
          id?: string
          intended_outcome?: string
          is_primary?: boolean
          project_id?: string
          target_count?: number | null
          updated_at?: string
          updated_by?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "project_focus_church_id_project_id_fkey"
            columns: ["church_id", "project_id"]
            isOneToOne: false
            referencedRelation: "projects"
            referencedColumns: ["church_id", "id"]
          },
        ]
      }
      project_focus_review: {
        Row: {
          area: Database["public"]["Enums"]["focus_area"]
          church_id: string
          id: string
          project_id: string
          rating: number
          reviewed_at: string
          reviewed_by: string | null
          story: string | null
        }
        ComputedFields: never
        Insert: {
          area: Database["public"]["Enums"]["focus_area"]
          church_id?: string
          id?: string
          project_id: string
          rating: number
          reviewed_at?: string
          reviewed_by?: string | null
          story?: string | null
        }
        Update: {
          area?: Database["public"]["Enums"]["focus_area"]
          church_id?: string
          id?: string
          project_id?: string
          rating?: number
          reviewed_at?: string
          reviewed_by?: string | null
          story?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "project_focus_review_church_id_project_id_fkey"
            columns: ["church_id", "project_id"]
            isOneToOne: false
            referencedRelation: "projects"
            referencedColumns: ["church_id", "id"]
          },
        ]
      }
      project_goals: {
        Row: {
          added_by: string | null
          church_id: string
          created_at: string
          goal_id: string
          project_id: string
        }
        ComputedFields: never
        Insert: {
          added_by?: string | null
          church_id?: string
          created_at?: string
          goal_id: string
          project_id: string
        }
        Update: {
          added_by?: string | null
          church_id?: string
          created_at?: string
          goal_id?: string
          project_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "project_goals_church_id_fkey"
            columns: ["church_id"]
            isOneToOne: false
            referencedRelation: "churches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "project_goals_church_id_goal_id_fkey"
            columns: ["church_id", "goal_id"]
            isOneToOne: false
            referencedRelation: "goals"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "project_goals_church_id_project_id_fkey"
            columns: ["church_id", "project_id"]
            isOneToOne: false
            referencedRelation: "projects"
            referencedColumns: ["church_id", "id"]
          },
        ]
      }
      project_inputs: {
        Row: {
          body: string | null
          church_id: string
          created_at: string
          due_on: string
          id: string
          is_required: boolean
          link_url: string | null
          project_id: string
          received_at: string | null
          requested_by: string | null
          requested_from_user_id: string
          status: Database["public"]["Enums"]["input_status"]
          title: string
          unit_id: string | null
        }
        ComputedFields: never
        Insert: {
          body?: string | null
          church_id?: string
          created_at?: string
          due_on: string
          id?: string
          is_required?: boolean
          link_url?: string | null
          project_id: string
          received_at?: string | null
          requested_by?: string | null
          requested_from_user_id: string
          status?: Database["public"]["Enums"]["input_status"]
          title: string
          unit_id?: string | null
        }
        Update: {
          body?: string | null
          church_id?: string
          created_at?: string
          due_on?: string
          id?: string
          is_required?: boolean
          link_url?: string | null
          project_id?: string
          received_at?: string | null
          requested_by?: string | null
          requested_from_user_id?: string
          status?: Database["public"]["Enums"]["input_status"]
          title?: string
          unit_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "project_inputs_church_id_project_id_fkey"
            columns: ["church_id", "project_id"]
            isOneToOne: false
            referencedRelation: "projects"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "project_inputs_church_id_requested_from_user_id_fkey"
            columns: ["church_id", "requested_from_user_id"]
            isOneToOne: false
            referencedRelation: "app_users"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "project_inputs_church_id_unit_id_fkey"
            columns: ["church_id", "unit_id"]
            isOneToOne: false
            referencedRelation: "units"
            referencedColumns: ["church_id", "id"]
          },
        ]
      }
      project_milestones: {
        Row: {
          church_id: string
          created_at: string
          created_by: string | null
          done_on: string | null
          due_on: string
          id: string
          output: string | null
          person_id: string | null
          project_id: string
          sort_order: number
          title: string
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          church_id?: string
          created_at?: string
          created_by?: string | null
          done_on?: string | null
          due_on: string
          id?: string
          output?: string | null
          person_id?: string | null
          project_id: string
          sort_order?: number
          title: string
          updated_at?: string
        }
        Update: {
          church_id?: string
          created_at?: string
          created_by?: string | null
          done_on?: string | null
          due_on?: string
          id?: string
          output?: string | null
          person_id?: string | null
          project_id?: string
          sort_order?: number
          title?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "project_milestones_church_id_fkey"
            columns: ["church_id"]
            isOneToOne: false
            referencedRelation: "churches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "project_milestones_church_id_project_id_fkey"
            columns: ["church_id", "project_id"]
            isOneToOne: false
            referencedRelation: "projects"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "project_milestones_person_fk"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "people"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "project_milestones_person_fk"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "v_engagement"
            referencedColumns: ["church_id", "person_id"]
          },
        ]
      }
      project_outcomes: {
        Row: {
          care_followups: number | null
          church_id: string
          connected_to_community: number | null
          decisions_for_christ: number | null
          first_time_guests: number | null
          guests_contacted_48h: number | null
          next_step_signups: number | null
          project_id: string
          updated_at: string
          updated_by: string | null
        }
        ComputedFields: never
        Insert: {
          care_followups?: number | null
          church_id?: string
          connected_to_community?: number | null
          decisions_for_christ?: number | null
          first_time_guests?: number | null
          guests_contacted_48h?: number | null
          next_step_signups?: number | null
          project_id: string
          updated_at?: string
          updated_by?: string | null
        }
        Update: {
          care_followups?: number | null
          church_id?: string
          connected_to_community?: number | null
          decisions_for_christ?: number | null
          first_time_guests?: number | null
          guests_contacted_48h?: number | null
          next_step_signups?: number | null
          project_id?: string
          updated_at?: string
          updated_by?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "project_outcomes_church_id_project_id_fkey"
            columns: ["church_id", "project_id"]
            isOneToOne: false
            referencedRelation: "projects"
            referencedColumns: ["church_id", "id"]
          },
        ]
      }
      project_types: {
        Row: {
          church_id: string
          created_at: string
          default_level: Database["public"]["Enums"]["project_level"]
          id: string
          is_active: boolean
          is_teci_kyc: boolean
          maturity_habit: boolean
          name: string
          newsletter_tag: string | null
        }
        ComputedFields: never
        Insert: {
          church_id?: string
          created_at?: string
          default_level?: Database["public"]["Enums"]["project_level"]
          id?: string
          is_active?: boolean
          is_teci_kyc?: boolean
          maturity_habit?: boolean
          name: string
          newsletter_tag?: string | null
        }
        Update: {
          church_id?: string
          created_at?: string
          default_level?: Database["public"]["Enums"]["project_level"]
          id?: string
          is_active?: boolean
          is_teci_kyc?: boolean
          maturity_habit?: boolean
          name?: string
          newsletter_tag?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "project_types_church_id_fkey"
            columns: ["church_id"]
            isOneToOne: false
            referencedRelation: "churches"
            referencedColumns: ["id"]
          },
        ]
      }
      projects: {
        Row: {
          approved_at: string | null
          approved_by: string | null
          church_id: string
          created_at: string
          decision_note: string | null
          description: string | null
          ends_at: string
          id: string
          is_event: boolean
          is_goal: boolean
          is_special_sunday: boolean
          is_sunday_service: boolean
          level: Database["public"]["Enums"]["project_level"]
          name: string
          origin: Database["public"]["Enums"]["project_origin"]
          origin_note: string | null
          owner_user_id: string
          programme_id: string | null
          purpose_id: string | null
          self_approved: boolean
          shortfall_action:
            | Database["public"]["Enums"]["shortfall_action"]
            | null
          shortfall_action_note: string | null
          site_id: string | null
          starts_at: string
          status: Database["public"]["Enums"]["project_status"]
          type_id: string | null
          unit_id: string | null
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          approved_at?: string | null
          approved_by?: string | null
          church_id?: string
          created_at?: string
          decision_note?: string | null
          description?: string | null
          ends_at: string
          id?: string
          is_event?: boolean
          is_goal?: boolean
          is_special_sunday?: boolean
          is_sunday_service?: boolean
          level: Database["public"]["Enums"]["project_level"]
          name: string
          origin?: Database["public"]["Enums"]["project_origin"]
          origin_note?: string | null
          owner_user_id?: string
          programme_id?: string | null
          purpose_id?: string | null
          self_approved?: boolean
          shortfall_action?:
            | Database["public"]["Enums"]["shortfall_action"]
            | null
          shortfall_action_note?: string | null
          site_id?: string | null
          starts_at: string
          status?: Database["public"]["Enums"]["project_status"]
          type_id?: string | null
          unit_id?: string | null
          updated_at?: string
        }
        Update: {
          approved_at?: string | null
          approved_by?: string | null
          church_id?: string
          created_at?: string
          decision_note?: string | null
          description?: string | null
          ends_at?: string
          id?: string
          is_event?: boolean
          is_goal?: boolean
          is_special_sunday?: boolean
          is_sunday_service?: boolean
          level?: Database["public"]["Enums"]["project_level"]
          name?: string
          origin?: Database["public"]["Enums"]["project_origin"]
          origin_note?: string | null
          owner_user_id?: string
          programme_id?: string | null
          purpose_id?: string | null
          self_approved?: boolean
          shortfall_action?:
            | Database["public"]["Enums"]["shortfall_action"]
            | null
          shortfall_action_note?: string | null
          site_id?: string | null
          starts_at?: string
          status?: Database["public"]["Enums"]["project_status"]
          type_id?: string | null
          unit_id?: string | null
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "projects_church_id_owner_user_id_fkey"
            columns: ["church_id", "owner_user_id"]
            isOneToOne: false
            referencedRelation: "app_users"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "projects_church_id_site_id_fkey"
            columns: ["church_id", "site_id"]
            isOneToOne: false
            referencedRelation: "sites"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "projects_church_id_type_id_fkey"
            columns: ["church_id", "type_id"]
            isOneToOne: false
            referencedRelation: "project_types"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "projects_church_id_unit_id_fkey"
            columns: ["church_id", "unit_id"]
            isOneToOne: false
            referencedRelation: "units"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "projects_programme_fk"
            columns: ["church_id", "programme_id"]
            isOneToOne: false
            referencedRelation: "unit_programmes"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "projects_purpose_fk"
            columns: ["church_id", "purpose_id"]
            isOneToOne: false
            referencedRelation: "purposes"
            referencedColumns: ["church_id", "id"]
          },
        ]
      }
      purposes: {
        Row: {
          church_id: string
          created_at: string
          description: string | null
          id: string
          name: string
        }
        ComputedFields: never
        Insert: {
          church_id?: string
          created_at?: string
          description?: string | null
          id?: string
          name: string
        }
        Update: {
          church_id?: string
          created_at?: string
          description?: string | null
          id?: string
          name?: string
        }
        Relationships: [
          {
            foreignKeyName: "purposes_church_id_fkey"
            columns: ["church_id"]
            isOneToOne: false
            referencedRelation: "churches"
            referencedColumns: ["id"]
          },
        ]
      }
      recognitions: {
        Row: {
          church_id: string
          created_at: string
          description: string
          id: string
          offered_to_meeting: boolean
          offered_to_newsletter: boolean
          person_agreed: boolean
          person_id: string
          recognised_by: string
          recognised_on: string
          unit_id: string
          updated_at: string
          value_id: string
        }
        ComputedFields: never
        Insert: {
          church_id?: string
          created_at?: string
          description: string
          id?: string
          offered_to_meeting?: boolean
          offered_to_newsletter?: boolean
          person_agreed?: boolean
          person_id: string
          recognised_by?: string
          recognised_on?: string
          unit_id: string
          updated_at?: string
          value_id: string
        }
        Update: {
          church_id?: string
          created_at?: string
          description?: string
          id?: string
          offered_to_meeting?: boolean
          offered_to_newsletter?: boolean
          person_agreed?: boolean
          person_id?: string
          recognised_by?: string
          recognised_on?: string
          unit_id?: string
          updated_at?: string
          value_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "recognitions_church_id_person_id_fkey"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "people"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "recognitions_church_id_person_id_fkey"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "v_engagement"
            referencedColumns: ["church_id", "person_id"]
          },
          {
            foreignKeyName: "recognitions_church_id_recognised_by_fkey"
            columns: ["church_id", "recognised_by"]
            isOneToOne: false
            referencedRelation: "app_users"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "recognitions_church_id_unit_id_fkey"
            columns: ["church_id", "unit_id"]
            isOneToOne: false
            referencedRelation: "units"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "recognitions_church_id_value_id_fkey"
            columns: ["church_id", "value_id"]
            isOneToOne: false
            referencedRelation: "core_values"
            referencedColumns: ["church_id", "id"]
          },
        ]
      }
      reusable_blocks: {
        Row: {
          body: string
          church_id: string
          id: string
          name: string
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          body: string
          church_id?: string
          id?: string
          name: string
          updated_at?: string
        }
        Update: {
          body?: string
          church_id?: string
          id?: string
          name?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "reusable_blocks_church_id_fkey"
            columns: ["church_id"]
            isOneToOne: false
            referencedRelation: "churches"
            referencedColumns: ["id"]
          },
        ]
      }
      role_assignments: {
        Row: {
          church_id: string
          created_at: string
          id: string
          is_active: boolean
          purpose_id: string | null
          role: Database["public"]["Enums"]["app_role"]
          unit_id: string | null
          user_id: string
        }
        ComputedFields: never
        Insert: {
          church_id?: string
          created_at?: string
          id?: string
          is_active?: boolean
          purpose_id?: string | null
          role: Database["public"]["Enums"]["app_role"]
          unit_id?: string | null
          user_id: string
        }
        Update: {
          church_id?: string
          created_at?: string
          id?: string
          is_active?: boolean
          purpose_id?: string | null
          role?: Database["public"]["Enums"]["app_role"]
          unit_id?: string | null
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "role_assignments_church_id_fkey"
            columns: ["church_id"]
            isOneToOne: false
            referencedRelation: "churches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "role_assignments_church_id_purpose_id_fkey"
            columns: ["church_id", "purpose_id"]
            isOneToOne: false
            referencedRelation: "purposes"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "role_assignments_church_id_unit_id_fkey"
            columns: ["church_id", "unit_id"]
            isOneToOne: false
            referencedRelation: "units"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "role_assignments_church_id_user_id_fkey"
            columns: ["church_id", "user_id"]
            isOneToOne: false
            referencedRelation: "app_users"
            referencedColumns: ["church_id", "id"]
          },
        ]
      }
      service_attendance: {
        Row: {
          cars: number | null
          church_id: string
          entered_at: string
          entered_by: string | null
          female_teachers: number | null
          females: number | null
          id: string
          infants: number | null
          instagram_viewers: number | null
          male_teachers: number | null
          males: number | null
          other_channel: string | null
          other_viewers: number | null
          section: Database["public"]["Enums"]["service_section"]
          service_date: string
          updated_at: string
          updated_by: string | null
          youtube_viewers: number | null
        }
        ComputedFields: never
        Insert: {
          cars?: number | null
          church_id?: string
          entered_at?: string
          entered_by?: string | null
          female_teachers?: number | null
          females?: number | null
          id?: string
          infants?: number | null
          instagram_viewers?: number | null
          male_teachers?: number | null
          males?: number | null
          other_channel?: string | null
          other_viewers?: number | null
          section: Database["public"]["Enums"]["service_section"]
          service_date: string
          updated_at?: string
          updated_by?: string | null
          youtube_viewers?: number | null
        }
        Update: {
          cars?: number | null
          church_id?: string
          entered_at?: string
          entered_by?: string | null
          female_teachers?: number | null
          females?: number | null
          id?: string
          infants?: number | null
          instagram_viewers?: number | null
          male_teachers?: number | null
          males?: number | null
          other_channel?: string | null
          other_viewers?: number | null
          section?: Database["public"]["Enums"]["service_section"]
          service_date?: string
          updated_at?: string
          updated_by?: string | null
          youtube_viewers?: number | null
        }
        Relationships: [
          {
            foreignKeyName: "service_attendance_church_id_fkey"
            columns: ["church_id"]
            isOneToOne: false
            referencedRelation: "churches"
            referencedColumns: ["id"]
          },
        ]
      }
      service_grid_blocks: {
        Row: {
          block_id: string
          church_id: string
          grid_id: string
          position: number
        }
        ComputedFields: never
        Insert: {
          block_id: string
          church_id?: string
          grid_id: string
          position: number
        }
        Update: {
          block_id?: string
          church_id?: string
          grid_id?: string
          position?: number
        }
        Relationships: [
          {
            foreignKeyName: "service_grid_blocks_church_id_block_id_fkey"
            columns: ["church_id", "block_id"]
            isOneToOne: false
            referencedRelation: "reusable_blocks"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "service_grid_blocks_church_id_grid_id_fkey"
            columns: ["church_id", "grid_id"]
            isOneToOne: false
            referencedRelation: "service_grids"
            referencedColumns: ["church_id", "id"]
          },
        ]
      }
      service_grids: {
        Row: {
          approved_at: string | null
          approved_by: string | null
          church_id: string
          finalised_at: string | null
          id: string
          is_sunday: boolean
          project_id: string
          service_date: string
          status: Database["public"]["Enums"]["grid_status"]
          theme: string | null
          updated_at: string
          version: number
        }
        ComputedFields: never
        Insert: {
          approved_at?: string | null
          approved_by?: string | null
          church_id?: string
          finalised_at?: string | null
          id?: string
          is_sunday?: boolean
          project_id: string
          service_date: string
          status?: Database["public"]["Enums"]["grid_status"]
          theme?: string | null
          updated_at?: string
          version?: number
        }
        Update: {
          approved_at?: string | null
          approved_by?: string | null
          church_id?: string
          finalised_at?: string | null
          id?: string
          is_sunday?: boolean
          project_id?: string
          service_date?: string
          status?: Database["public"]["Enums"]["grid_status"]
          theme?: string | null
          updated_at?: string
          version?: number
        }
        Relationships: [
          {
            foreignKeyName: "service_grids_church_id_project_id_fkey"
            columns: ["church_id", "project_id"]
            isOneToOne: false
            referencedRelation: "projects"
            referencedColumns: ["church_id", "id"]
          },
        ]
      }
      service_report_sections: {
        Row: {
          church_id: string
          created_at: string
          id: string
          is_active: boolean
          name: string
          section: Database["public"]["Enums"]["service_section"]
          sort_order: number
          unit_id: string | null
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          church_id?: string
          created_at?: string
          id?: string
          is_active?: boolean
          name: string
          section: Database["public"]["Enums"]["service_section"]
          sort_order: number
          unit_id?: string | null
          updated_at?: string
        }
        Update: {
          church_id?: string
          created_at?: string
          id?: string
          is_active?: boolean
          name?: string
          section?: Database["public"]["Enums"]["service_section"]
          sort_order?: number
          unit_id?: string | null
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "service_report_sections_church_id_fkey"
            columns: ["church_id"]
            isOneToOne: false
            referencedRelation: "churches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "service_report_sections_church_id_unit_id_fkey"
            columns: ["church_id", "unit_id"]
            isOneToOne: false
            referencedRelation: "units"
            referencedColumns: ["church_id", "id"]
          },
        ]
      }
      service_segments: {
        Row: {
          church_id: string
          duration_minutes: number
          grid_id: string
          id: string
          led_by_person_id: string | null
          led_by_text: string | null
          led_by_unit_id: string | null
          position: number
          starts_at: string
          sub_points: string[]
          title: string
        }
        ComputedFields: never
        Insert: {
          church_id?: string
          duration_minutes: number
          grid_id: string
          id?: string
          led_by_person_id?: string | null
          led_by_text?: string | null
          led_by_unit_id?: string | null
          position: number
          starts_at: string
          sub_points?: string[]
          title: string
        }
        Update: {
          church_id?: string
          duration_minutes?: number
          grid_id?: string
          id?: string
          led_by_person_id?: string | null
          led_by_text?: string | null
          led_by_unit_id?: string | null
          position?: number
          starts_at?: string
          sub_points?: string[]
          title?: string
        }
        Relationships: [
          {
            foreignKeyName: "service_segments_church_id_grid_id_fkey"
            columns: ["church_id", "grid_id"]
            isOneToOne: false
            referencedRelation: "service_grids"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "service_segments_church_id_led_by_person_id_fkey"
            columns: ["church_id", "led_by_person_id"]
            isOneToOne: false
            referencedRelation: "people"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "service_segments_church_id_led_by_person_id_fkey"
            columns: ["church_id", "led_by_person_id"]
            isOneToOne: false
            referencedRelation: "v_engagement"
            referencedColumns: ["church_id", "person_id"]
          },
          {
            foreignKeyName: "service_segments_church_id_led_by_unit_id_fkey"
            columns: ["church_id", "led_by_unit_id"]
            isOneToOne: false
            referencedRelation: "units"
            referencedColumns: ["church_id", "id"]
          },
        ]
      }
      sites: {
        Row: {
          area: string | null
          church_id: string
          created_at: string
          id: string
          name: string
        }
        ComputedFields: never
        Insert: {
          area?: string | null
          church_id?: string
          created_at?: string
          id?: string
          name: string
        }
        Update: {
          area?: string | null
          church_id?: string
          created_at?: string
          id?: string
          name?: string
        }
        Relationships: [
          {
            foreignKeyName: "sites_church_id_fkey"
            columns: ["church_id"]
            isOneToOne: false
            referencedRelation: "churches"
            referencedColumns: ["id"]
          },
        ]
      }
      team_demand: {
        Row: {
          church_id: string
          church_role_id: string | null
          created_at: string
          hours: number | null
          id: string
          on_date: string
          project_id: string
          slots_needed: number
          unit_id: string
        }
        ComputedFields: never
        Insert: {
          church_id?: string
          church_role_id?: string | null
          created_at?: string
          hours?: number | null
          id?: string
          on_date: string
          project_id: string
          slots_needed: number
          unit_id: string
        }
        Update: {
          church_id?: string
          church_role_id?: string | null
          created_at?: string
          hours?: number | null
          id?: string
          on_date?: string
          project_id?: string
          slots_needed?: number
          unit_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "team_demand_church_id_church_role_id_fkey"
            columns: ["church_id", "church_role_id"]
            isOneToOne: false
            referencedRelation: "church_roles"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "team_demand_church_id_project_id_fkey"
            columns: ["church_id", "project_id"]
            isOneToOne: false
            referencedRelation: "projects"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "team_demand_church_id_unit_id_fkey"
            columns: ["church_id", "unit_id"]
            isOneToOne: false
            referencedRelation: "units"
            referencedColumns: ["church_id", "id"]
          },
        ]
      }
      teci_stages: {
        Row: {
          church_id: string
          completion_criteria: string | null
          created_at: string
          description: string | null
          id: string
          name: string
          stage_no: number
        }
        ComputedFields: never
        Insert: {
          church_id?: string
          completion_criteria?: string | null
          created_at?: string
          description?: string | null
          id?: string
          name: string
          stage_no: number
        }
        Update: {
          church_id?: string
          completion_criteria?: string | null
          created_at?: string
          description?: string | null
          id?: string
          name?: string
          stage_no?: number
        }
        Relationships: [
          {
            foreignKeyName: "teci_stages_church_id_fkey"
            columns: ["church_id"]
            isOneToOne: false
            referencedRelation: "churches"
            referencedColumns: ["id"]
          },
        ]
      }
      unit_focus_reflections: {
        Row: {
          area: Database["public"]["Enums"]["focus_area"]
          church_id: string
          id: string
          next_step: string | null
          quarter_start: string
          unit_id: string
          updated_at: string
          updated_by: string | null
          went_well: string | null
        }
        ComputedFields: never
        Insert: {
          area: Database["public"]["Enums"]["focus_area"]
          church_id?: string
          id?: string
          next_step?: string | null
          quarter_start: string
          unit_id: string
          updated_at?: string
          updated_by?: string | null
          went_well?: string | null
        }
        Update: {
          area?: Database["public"]["Enums"]["focus_area"]
          church_id?: string
          id?: string
          next_step?: string | null
          quarter_start?: string
          unit_id?: string
          updated_at?: string
          updated_by?: string | null
          went_well?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "unit_focus_reflections_church_id_unit_id_fkey"
            columns: ["church_id", "unit_id"]
            isOneToOne: false
            referencedRelation: "units"
            referencedColumns: ["church_id", "id"]
          },
        ]
      }
      unit_memberships: {
        Row: {
          approved_by: string | null
          church_id: string
          church_role_id: string | null
          created_at: string
          ended_on: string | null
          id: string
          is_team_leader: boolean
          joined_on: string
          leadership_stage_id: string | null
          person_id: string
          status: Database["public"]["Enums"]["membership_status"]
          unit_id: string
        }
        ComputedFields: never
        Insert: {
          approved_by?: string | null
          church_id?: string
          church_role_id?: string | null
          created_at?: string
          ended_on?: string | null
          id?: string
          is_team_leader?: boolean
          joined_on?: string
          leadership_stage_id?: string | null
          person_id: string
          status?: Database["public"]["Enums"]["membership_status"]
          unit_id: string
        }
        Update: {
          approved_by?: string | null
          church_id?: string
          church_role_id?: string | null
          created_at?: string
          ended_on?: string | null
          id?: string
          is_team_leader?: boolean
          joined_on?: string
          leadership_stage_id?: string | null
          person_id?: string
          status?: Database["public"]["Enums"]["membership_status"]
          unit_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "unit_memberships_church_id_church_role_id_fkey"
            columns: ["church_id", "church_role_id"]
            isOneToOne: false
            referencedRelation: "church_roles"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "unit_memberships_church_id_leadership_stage_id_fkey"
            columns: ["church_id", "leadership_stage_id"]
            isOneToOne: false
            referencedRelation: "leadership_stages"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "unit_memberships_church_id_person_id_fkey"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "people"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "unit_memberships_church_id_person_id_fkey"
            columns: ["church_id", "person_id"]
            isOneToOne: false
            referencedRelation: "v_engagement"
            referencedColumns: ["church_id", "person_id"]
          },
          {
            foreignKeyName: "unit_memberships_church_id_unit_id_fkey"
            columns: ["church_id", "unit_id"]
            isOneToOne: false
            referencedRelation: "units"
            referencedColumns: ["church_id", "id"]
          },
        ]
      }
      unit_programmes: {
        Row: {
          church_id: string
          created_at: string
          description: string | null
          id: string
          is_active: boolean
          name: string
          report_area: Database["public"]["Enums"]["programme_area"] | null
          unit_id: string
        }
        ComputedFields: never
        Insert: {
          church_id?: string
          created_at?: string
          description?: string | null
          id?: string
          is_active?: boolean
          name: string
          report_area?: Database["public"]["Enums"]["programme_area"] | null
          unit_id: string
        }
        Update: {
          church_id?: string
          created_at?: string
          description?: string | null
          id?: string
          is_active?: boolean
          name?: string
          report_area?: Database["public"]["Enums"]["programme_area"] | null
          unit_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "unit_programmes_church_id_fkey"
            columns: ["church_id"]
            isOneToOne: false
            referencedRelation: "churches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "unit_programmes_church_id_unit_id_fkey"
            columns: ["church_id", "unit_id"]
            isOneToOne: false
            referencedRelation: "units"
            referencedColumns: ["church_id", "id"]
          },
        ]
      }
      units: {
        Row: {
          church_id: string
          created_at: string
          id: string
          is_active: boolean
          name: string
          objectives: string | null
          purpose_id: string | null
          regular_monthly_need: number
          scope: string | null
          target_headcount: number | null
        }
        ComputedFields: never
        Insert: {
          church_id?: string
          created_at?: string
          id?: string
          is_active?: boolean
          name: string
          objectives?: string | null
          purpose_id?: string | null
          regular_monthly_need?: number
          scope?: string | null
          target_headcount?: number | null
        }
        Update: {
          church_id?: string
          created_at?: string
          id?: string
          is_active?: boolean
          name?: string
          objectives?: string | null
          purpose_id?: string | null
          regular_monthly_need?: number
          scope?: string | null
          target_headcount?: number | null
        }
        Relationships: [
          {
            foreignKeyName: "units_church_id_fkey"
            columns: ["church_id"]
            isOneToOne: false
            referencedRelation: "churches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "units_church_id_purpose_id_fkey"
            columns: ["church_id", "purpose_id"]
            isOneToOne: false
            referencedRelation: "purposes"
            referencedColumns: ["church_id", "id"]
          },
        ]
      }
    }
    Views: {
      v_engagement: {
        Row: {
          church_id: string | null
          engagement: string | null
          last_served: string | null
          person_id: string | null
        }
        ComputedFields: never
        Relationships: [
          {
            foreignKeyName: "people_church_id_fkey"
            columns: ["church_id"]
            isOneToOne: false
            referencedRelation: "churches"
            referencedColumns: ["id"]
          },
        ]
      }
      v_project_inputs: {
        Row: {
          body: string | null
          church_id: string | null
          created_at: string | null
          display_status: string | null
          due_on: string | null
          id: string | null
          is_required: boolean | null
          link_url: string | null
          project_id: string | null
          received_at: string | null
          requested_by: string | null
          requested_from_user_id: string | null
          status: Database["public"]["Enums"]["input_status"] | null
          title: string | null
          unit_id: string | null
        }
        ComputedFields: never
        Insert: {
          body?: string | null
          church_id?: string | null
          created_at?: string | null
          display_status?: never
          due_on?: string | null
          id?: string | null
          is_required?: boolean | null
          link_url?: string | null
          project_id?: string | null
          received_at?: string | null
          requested_by?: string | null
          requested_from_user_id?: string | null
          status?: Database["public"]["Enums"]["input_status"] | null
          title?: string | null
          unit_id?: string | null
        }
        Update: {
          body?: string | null
          church_id?: string | null
          created_at?: string | null
          display_status?: never
          due_on?: string | null
          id?: string | null
          is_required?: boolean | null
          link_url?: string | null
          project_id?: string | null
          received_at?: string | null
          requested_by?: string | null
          requested_from_user_id?: string | null
          status?: Database["public"]["Enums"]["input_status"] | null
          title?: string | null
          unit_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "project_inputs_church_id_project_id_fkey"
            columns: ["church_id", "project_id"]
            isOneToOne: false
            referencedRelation: "projects"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "project_inputs_church_id_requested_from_user_id_fkey"
            columns: ["church_id", "requested_from_user_id"]
            isOneToOne: false
            referencedRelation: "app_users"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "project_inputs_church_id_unit_id_fkey"
            columns: ["church_id", "unit_id"]
            isOneToOne: false
            referencedRelation: "units"
            referencedColumns: ["church_id", "id"]
          },
        ]
      }
      v_service_segments: {
        Row: {
          church_id: string | null
          duration_minutes: number | null
          ends_at: string | null
          grid_id: string | null
          id: string | null
          led_by_person_id: string | null
          led_by_text: string | null
          led_by_unit_id: string | null
          position: number | null
          starts_at: string | null
          sub_points: string[] | null
          title: string | null
        }
        ComputedFields: never
        Insert: {
          church_id?: string | null
          duration_minutes?: number | null
          ends_at?: never
          grid_id?: string | null
          id?: string | null
          led_by_person_id?: string | null
          led_by_text?: string | null
          led_by_unit_id?: string | null
          position?: number | null
          starts_at?: string | null
          sub_points?: string[] | null
          title?: string | null
        }
        Update: {
          church_id?: string | null
          duration_minutes?: number | null
          ends_at?: never
          grid_id?: string | null
          id?: string | null
          led_by_person_id?: string | null
          led_by_text?: string | null
          led_by_unit_id?: string | null
          position?: number | null
          starts_at?: string | null
          sub_points?: string[] | null
          title?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "service_segments_church_id_grid_id_fkey"
            columns: ["church_id", "grid_id"]
            isOneToOne: false
            referencedRelation: "service_grids"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "service_segments_church_id_led_by_person_id_fkey"
            columns: ["church_id", "led_by_person_id"]
            isOneToOne: false
            referencedRelation: "people"
            referencedColumns: ["church_id", "id"]
          },
          {
            foreignKeyName: "service_segments_church_id_led_by_person_id_fkey"
            columns: ["church_id", "led_by_person_id"]
            isOneToOne: false
            referencedRelation: "v_engagement"
            referencedColumns: ["church_id", "person_id"]
          },
          {
            foreignKeyName: "service_segments_church_id_led_by_unit_id_fkey"
            columns: ["church_id", "led_by_unit_id"]
            isOneToOne: false
            referencedRelation: "units"
            referencedColumns: ["church_id", "id"]
          },
        ]
      }
    }
    Functions: {
      anonymise_person: { Args: { p_person: string }; Returns: undefined }
      baptism_counts: {
        Args: { p_month: string }
        Returns: {
          holy_spirit_baptisms: number
          water_baptisms: number
        }[]
      }
      capacity_calendar: {
        Args: { p_year: number }
        Returns: {
          month: string
          spare: number
          unit_id: string
          unit_name: string
        }[]
      }
      church_dashboard: { Args: Record<PropertyKey, never>; Returns: Json }
      claim_invitation_email: {
        Args: { p_limit: number; p_user: string }
        Returns: string
      }
      combined_senior_roles: {
        Args: Record<PropertyKey, never>
        Returns: {
          user_id: string
        }[]
      }
      create_member: {
        Args: {
          p_church_role?: string
          p_faith?: Json
          p_is_team_leader?: boolean
          p_leadership_stage?: string
          p_person: Json
          p_unit: string
        }
        Returns: string
      }
      create_sunday_service: {
        Args: {
          p_date: string
          p_ends?: string
          p_site?: string
          p_starts?: string
          p_theme?: string
        }
        Returns: string
      }
      decide_serving_approval: {
        Args: { p_approve: boolean; p_id: string; p_kind: string }
        Returns: undefined
      }
      event_attendance_candidates: {
        Args: { p_on: string; p_project: string }
        Returns: {
          attended: boolean
          display_name: string
          person_id: string
          rsvp: boolean
        }[]
      }
      export_person: { Args: { p_person: string }; Returns: Json }
      fair_share: { Args: { p_month: string }; Returns: Json }
      focus_areas_summary: { Args: { p_quarter?: string }; Returns: Json }
      get_event_safeguarding: { Args: { p_project: string }; Returns: string }
      get_one_to_one_walk: { Args: { p_one_to_one: string }; Returns: string }
      get_pastoral_notes: {
        Args: { p_person: string }
        Returns: {
          author_id: string
          church_id: string
          created_at: string
          follow_up_on: string | null
          id: string
          note: string
          person_id: string
        }[]
        SetofOptions: {
          from: "*"
          to: "pastoral_notes"
          isOneToOne: false
          isSetofReturn: true
        }
      }
      get_person_faith: {
        Args: { p_person: string }
        Returns: {
          church_id: string
          holy_spirit_baptism: boolean
          holy_spirit_baptism_date: string | null
          person_id: string
          salvation_date: string | null
          speaks_in_tongues: boolean
          speaks_in_tongues_date: string | null
          updated_at: string
          updated_by: string | null
          water_baptism: boolean
          water_baptism_date: string | null
        }[]
        SetofOptions: {
          from: "*"
          to: "person_faith"
          isOneToOne: false
          isSetofReturn: true
        }
      }
      get_person_pathway: {
        Args: { p_person: string }
        Returns: {
          id: string
          reached_on: string
          recorded_at: string
          stage_id: string
          stage_name: string
          stage_no: number
        }[]
      }
      goals_i_decide: { Args: { p_year: number }; Returns: string[] }
      goals_overview: {
        Args: { p_year: number }
        Returns: {
          goal_id: string
          latest_quarter: string
          latest_value: number
          projects: number
          projects_done: number
          team_goals: number
        }[]
      }
      import_members: {
        Args: { p_rows: Json; p_skip_existing?: boolean }
        Returns: Json
      }
      import_service_attendance: { Args: { p_rows: Json }; Returns: number }
      kyc_duplicate_check: { Args: { p_contacts: Json }; Returns: Json }
      leaders_carrying_too_much: {
        Args: Record<PropertyKey, never>
        Returns: {
          committee_seats: number
          committees_over: boolean
          display_name: string
          live_projects: number
          roles_over: boolean
          team_roles: number
          user_id: string
        }[]
      }
      log_export: {
        Args: { p_row_count: number; p_scope: string }
        Returns: undefined
      }
      maturity_report: { Args: { p_quarter?: string }; Returns: Json }
      monthly_report_figures: {
        Args: { p_month: string }
        Returns: {
          active_volunteers: number
          holy_spirit_baptisms: number
          inactive: number
          new_members: number
          occasional: number
          one_to_ones_done: number
          people_baptised_water: number
        }[]
      }
      newsletter_celebrations: {
        Args: { p_issue_month: string }
        Returns: {
          day: number
          display_name: string
          kind: string
          month: number
        }[]
      }
      newsletter_claim_due: {
        Args: Record<PropertyKey, never>
        Returns: {
          church_id: string
          issue_id: string
          live: boolean
        }[]
      }
      newsletter_finish: {
        Args: { p_error?: string; p_issue: string }
        Returns: string
      }
      newsletter_issue_content: { Args: { p_issue: string }; Returns: Json }
      newsletter_issue_stats: {
        Args: { p_issue: string }
        Returns: {
          item: string
          label: string
          total: number
        }[]
      }
      newsletter_next_recipients: {
        Args: { p_issue: string; p_limit?: number }
        Returns: {
          email: string
          first_name: string
          links: Json
          person_id: string
        }[]
      }
      newsletter_recipient_count: {
        Args: Record<PropertyKey, never>
        Returns: number
      }
      newsletter_recognitions: {
        Args: { p_issue_month: string }
        Returns: {
          description: string
          display_name: string
          recognised_on: string
          value_letter: string
          value_name: string
        }[]
      }
      newsletter_record_deliveries: {
        Args: { p_issue: string; p_rows: Json }
        Returns: number
      }
      newsletter_release_deliveries: {
        Args: { p_issue: string; p_rows: Json }
        Returns: number
      }
      newsletter_send_content: { Args: { p_issue: string }; Returns: Json }
      newsletter_test_send: { Args: { p_issue: string }; Returns: string[] }
      peek_email_link: { Args: { p_token: string }; Returns: Json }
      pending_invitations: {
        Args: Record<PropertyKey, never>
        Returns: {
          invited_at: string
          user_id: string
        }[]
      }
      person_engagement: {
        Args: { p_person: string; p_quarter?: string }
        Returns: Json
      }
      programme_report_figures: {
        Args: {
          p_area: Database["public"]["Enums"]["programme_area"]
          p_month: string
          p_unit: string
        }
        Returns: Json
      }
      project_readiness: { Args: { p_project: string }; Returns: Json }
      redeem_email_link: { Args: { p_token: string }; Returns: string }
      remove_person_pathway: { Args: { p_entry: string }; Returns: undefined }
      reorder_segments: {
        Args: { p_grid: string; p_segments: string[] }
        Returns: undefined
      }
      restore_service_attendance: { Args: { p_rows: Json }; Returns: number }
      rota_candidates: {
        Args: { p_date: string; p_unit: string }
        Returns: {
          church_role_id: string
          first_name: string
          hours_limit: number
          hours_used: number
          on_holiday: boolean
          person_id: string
          serving_that_day: boolean
          slot_limit: number
          slots_used: number
          sundays_allowed: number
          sundays_served: number
          surname: string
        }[]
      }
      run_of_show_rights: {
        Args: { p_grid: string }
        Returns: {
          can_approve: boolean
          can_edit: boolean
          is_sunday: boolean
        }[]
      }
      serving_approvals: {
        Args: { p_days?: number }
        Returns: {
          decided_at: string
          decided_by: string
          ends_on: string
          kind: string
          overlapping: number
          person_name: string
          project_name: string
          request_id: string
          requested_at: string
          starts_on: string
          state: string
          unit_name: string
        }[]
      }
      set_event_safeguarding: {
        Args: { p_notes: string; p_project: string }
        Returns: undefined
      }
      set_one_to_one_walk: {
        Args: { p_notes: string; p_one_to_one: string }
        Returns: undefined
      }
      set_person_faith: {
        Args: {
          p_holy_spirit_baptism: boolean
          p_holy_spirit_baptism_date: string
          p_person: string
          p_salvation_date: string
          p_speaks_in_tongues: boolean
          p_speaks_in_tongues_date: string
          p_water_baptism: boolean
          p_water_baptism_date: string
        }
        Returns: undefined
      }
      set_person_pathway: {
        Args: { p_person: string; p_reached_on?: string; p_stage: string }
        Returns: string
      }
      start_newsletter_issue: { Args: { p_month: string }; Returns: string }
      start_run_of_show: { Args: { p_project: string }; Returns: string }
      team_engagement: {
        Args: { p_quarter?: string; p_unit: string }
        Returns: Json
      }
      unit_dashboard: { Args: { p_unit: string }; Returns: Json }
      values_in_action_counts: {
        Args: { p_from: string; p_to: string; p_unit?: string }
        Returns: {
          letter: string
          recognitions: number
          value_name: string
        }[]
      }
      volunteer_shortfalls: {
        Args: { p_unit?: string }
        Returns: {
          grid_id: string
          is_sunday_service: boolean
          month: string
          project_id: string
          project_name: string
          project_status: Database["public"]["Enums"]["project_status"]
          slots_needed: number
          spare: number
          unit_id: string
          unit_name: string
        }[]
      }
      withdraw_recognition_sharing: {
        Args: { p_recognition: string }
        Returns: undefined
      }
    }
    Enums: {
      action_status: "open" | "done"
      app_role:
        | "resident_pastor"
        | "purpose_head"
        | "gsquad_coordinator"
        | "teci_coordinator"
        | "unit_lead"
        | "deputy_unit_lead"
        | "operations_lead"
        | "pastoral_lead"
        | "newsletter_editor"
        | "finance"
      asset_status: "not_started" | "in_progress" | "done"
      assignment_status:
        | "planned"
        | "served"
        | "no_show"
        | "cancelled"
        | "pending_approval"
      assimilation_step:
        | "welcomed"
        | "values_session"
        | "first_serve_with_buddy"
        | "met_other_teams"
        | "day_30_conversation"
        | "day_90_conversation"
      budget_status: "not_needed" | "pending" | "approved" | "rejected"
      calendar_check: "not_checked" | "confirmed" | "conflict"
      community_category: "interest" | "location"
      course_kind: "discipleship" | "leadership"
      event_complexity: "low" | "moderate" | "high"
      event_size: "small" | "medium" | "large"
      flag_source:
        | "inactive"
        | "over_limit_two_months"
        | "new_90_days"
        | "many_units"
        | "manual"
        | "leader_load"
      flag_status: "open" | "closed"
      focus_area:
        | "discipleship"
        | "assimilation"
        | "pastoral_care"
        | "soul_winning"
      funding_kind: "free" | "ticketed" | "ministry_budget"
      goal_status: "draft" | "submitted" | "approved" | "retired"
      grid_status: "draft" | "finalised" | "approved"
      growth_progress: "done" | "in_progress" | "not_yet"
      input_status: "requested" | "received"
      issue_status:
        | "draft"
        | "awaiting_coordinator"
        | "awaiting_pastor"
        | "approved"
        | "sent"
      leadership_change: "appointed" | "ended"
      link_purpose: "rsvp" | "react" | "unsubscribe"
      marital_status: "single" | "married"
      membership_status: "pending_approval" | "active" | "ended"
      mentor_kind: "buddy" | "apprentice" | "discipleship"
      newsletter_item_kind: "win" | "notice"
      person_status: "active" | "paused" | "left"
      programme_area: "maturity" | "evangelism" | "assimilation"
      project_level: "unit" | "church"
      project_origin: "tec" | "network" | "global"
      project_status:
        | "draft"
        | "submitted"
        | "approved"
        | "in_progress"
        | "done"
        | "cancelled"
      reaction_kind: "heart" | "pray" | "fire" | "clap"
      report_status: "draft" | "submitted"
      role_permanence: "operational" | "project"
      service_section:
        | "service_experience"
        | "junior_church"
        | "teenz_nation"
        | "communications"
        | "assimilation"
        | "new_believers"
      serving_feeling:
        | "thriving"
        | "doing_well"
        | "finding_it_hard"
        | "overstretched"
      shortfall_action: "move" | "scale_down" | "borrow" | "recruit"
      support_need:
        | "none"
        | "training"
        | "fewer_slots"
        | "change_of_role"
        | "pastoral_check_in"
      venue_kind: "internal" | "external"
    }
    CompositeTypes: {
      [_ in never]: never
    }
  }
}

type DatabaseWithoutInternals = Omit<Database, "__InternalSupabase">

type DefaultSchema = DatabaseWithoutInternals[Extract<keyof Database, "public">]

export type Tables<
  DefaultSchemaTableNameOrOptions extends
    | keyof (DefaultSchema["Tables"] & DefaultSchema["Views"])
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends (DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
        DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])
    : never) = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
      DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])[TableName] extends {
      Row: infer R
    }
    ? R
    : never
  : DefaultSchemaTableNameOrOptions extends keyof (DefaultSchema["Tables"] &
        DefaultSchema["Views"])
    ? (DefaultSchema["Tables"] &
        DefaultSchema["Views"])[DefaultSchemaTableNameOrOptions] extends {
        Row: infer R
      }
      ? R
      : never
    : never

export type TablesInsert<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends (DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never) = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Insert: infer I
    }
    ? I
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
    ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
        Insert: infer I
      }
      ? I
      : never
    : never

export type TablesUpdate<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends (DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never) = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Update: infer U
    }
    ? U
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
    ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
        Update: infer U
      }
      ? U
      : never
    : never

export type Enums<
  DefaultSchemaEnumNameOrOptions extends
    | keyof DefaultSchema["Enums"]
    | { schema: keyof DatabaseWithoutInternals },
  EnumName extends (DefaultSchemaEnumNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"]
    : never) = never,
> = DefaultSchemaEnumNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"][EnumName]
  : DefaultSchemaEnumNameOrOptions extends keyof DefaultSchema["Enums"]
    ? DefaultSchema["Enums"][DefaultSchemaEnumNameOrOptions]
    : never

export type CompositeTypes<
  PublicCompositeTypeNameOrOptions extends
    | keyof DefaultSchema["CompositeTypes"]
    | { schema: keyof DatabaseWithoutInternals },
  CompositeTypeName extends (PublicCompositeTypeNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"]
    : never) = never,
> = PublicCompositeTypeNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"][CompositeTypeName]
  : PublicCompositeTypeNameOrOptions extends keyof DefaultSchema["CompositeTypes"]
    ? DefaultSchema["CompositeTypes"][PublicCompositeTypeNameOrOptions]
    : never

export const Constants = {
  public: {
    Enums: {
      action_status: ["open", "done"],
      app_role: [
        "resident_pastor",
        "purpose_head",
        "gsquad_coordinator",
        "teci_coordinator",
        "unit_lead",
        "deputy_unit_lead",
        "operations_lead",
        "pastoral_lead",
        "newsletter_editor",
        "finance",
      ],
      asset_status: ["not_started", "in_progress", "done"],
      assignment_status: [
        "planned",
        "served",
        "no_show",
        "cancelled",
        "pending_approval",
      ],
      assimilation_step: [
        "welcomed",
        "values_session",
        "first_serve_with_buddy",
        "met_other_teams",
        "day_30_conversation",
        "day_90_conversation",
      ],
      budget_status: ["not_needed", "pending", "approved", "rejected"],
      calendar_check: ["not_checked", "confirmed", "conflict"],
      community_category: ["interest", "location"],
      course_kind: ["discipleship", "leadership"],
      event_complexity: ["low", "moderate", "high"],
      event_size: ["small", "medium", "large"],
      flag_source: [
        "inactive",
        "over_limit_two_months",
        "new_90_days",
        "many_units",
        "manual",
        "leader_load",
      ],
      flag_status: ["open", "closed"],
      focus_area: [
        "discipleship",
        "assimilation",
        "pastoral_care",
        "soul_winning",
      ],
      funding_kind: ["free", "ticketed", "ministry_budget"],
      goal_status: ["draft", "submitted", "approved", "retired"],
      grid_status: ["draft", "finalised", "approved"],
      growth_progress: ["done", "in_progress", "not_yet"],
      input_status: ["requested", "received"],
      issue_status: [
        "draft",
        "awaiting_coordinator",
        "awaiting_pastor",
        "approved",
        "sent",
      ],
      leadership_change: ["appointed", "ended"],
      link_purpose: ["rsvp", "react", "unsubscribe"],
      marital_status: ["single", "married"],
      membership_status: ["pending_approval", "active", "ended"],
      mentor_kind: ["buddy", "apprentice", "discipleship"],
      newsletter_item_kind: ["win", "notice"],
      person_status: ["active", "paused", "left"],
      programme_area: ["maturity", "evangelism", "assimilation"],
      project_level: ["unit", "church"],
      project_origin: ["tec", "network", "global"],
      project_status: [
        "draft",
        "submitted",
        "approved",
        "in_progress",
        "done",
        "cancelled",
      ],
      reaction_kind: ["heart", "pray", "fire", "clap"],
      report_status: ["draft", "submitted"],
      role_permanence: ["operational", "project"],
      service_section: [
        "service_experience",
        "junior_church",
        "teenz_nation",
        "communications",
        "assimilation",
        "new_believers",
      ],
      serving_feeling: [
        "thriving",
        "doing_well",
        "finding_it_hard",
        "overstretched",
      ],
      shortfall_action: ["move", "scale_down", "borrow", "recruit"],
      support_need: [
        "none",
        "training",
        "fewer_slots",
        "change_of_role",
        "pastoral_check_in",
      ],
      venue_kind: ["internal", "external"],
    },
  },
} as const
