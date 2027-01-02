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
      activity_logs: {
        Row: {
          action: Database["public"]["Enums"]["activity_action"]
          created_at: string
          id: string
          new_value: Json | null
          old_value: Json | null
          project_id: string | null
          target_user_id: string | null
          task_id: string | null
          user_id: string | null
          workspace_id: string | null
        }
        ComputedFields: never
        Insert: {
          action: Database["public"]["Enums"]["activity_action"]
          created_at?: string
          id?: string
          new_value?: Json | null
          old_value?: Json | null
          project_id?: string | null
          target_user_id?: string | null
          task_id?: string | null
          user_id?: string | null
          workspace_id?: string | null
        }
        Update: {
          action?: Database["public"]["Enums"]["activity_action"]
          created_at?: string
          id?: string
          new_value?: Json | null
          old_value?: Json | null
          project_id?: string | null
          target_user_id?: string | null
          task_id?: string | null
          user_id?: string | null
          workspace_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "activity_logs_project_id_fkey"
            columns: ["project_id"]
            isOneToOne: false
            referencedRelation: "projects"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "activity_logs_target_user_id_fkey"
            columns: ["target_user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "activity_logs_task_id_fkey"
            columns: ["task_id"]
            isOneToOne: false
            referencedRelation: "tasks"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "activity_logs_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "activity_logs_workspace_id_fkey"
            columns: ["workspace_id"]
            isOneToOne: false
            referencedRelation: "workspaces"
            referencedColumns: ["id"]
          },
        ]
      }
      app_error_log: {
        Row: {
          code: string
          digest: string | null
          hour: string
          id: number
          kind: string
          last_seen_at: string
          message: string
          occurrences: number
          route: string
        }
        ComputedFields: never
        Insert: {
          code?: string
          digest?: string | null
          hour: string
          id?: never
          kind: string
          last_seen_at?: string
          message: string
          occurrences?: number
          route: string
        }
        Update: {
          code?: string
          digest?: string | null
          hour?: string
          id?: never
          kind?: string
          last_seen_at?: string
          message?: string
          occurrences?: number
          route?: string
        }
        Relationships: []
      }
      attendance_audit_log: {
        Row: {
          action: string
          actor_id: string | null
          created_at: string
          details: Json
          id: number
          record_id: string | null
          record_type: string
          target_user_id: string | null
          workspace_id: string | null
        }
        ComputedFields: never
        Insert: {
          action: string
          actor_id?: string | null
          created_at?: string
          details?: Json
          id?: never
          record_id?: string | null
          record_type: string
          target_user_id?: string | null
          workspace_id?: string | null
        }
        Update: {
          action?: string
          actor_id?: string | null
          created_at?: string
          details?: Json
          id?: never
          record_id?: string | null
          record_type?: string
          target_user_id?: string | null
          workspace_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "attendance_audit_log_actor_id_fkey"
            columns: ["actor_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "attendance_audit_log_target_user_id_fkey"
            columns: ["target_user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "attendance_audit_log_workspace_id_fkey"
            columns: ["workspace_id"]
            isOneToOne: false
            referencedRelation: "workspaces"
            referencedColumns: ["id"]
          },
        ]
      }
      attendance_breaks: {
        Row: {
          created_at: string
          ended_at: string | null
          id: string
          session_id: string
          started_at: string
          user_id: string
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          ended_at?: string | null
          id?: string
          session_id: string
          started_at?: string
          user_id: string
        }
        Update: {
          created_at?: string
          ended_at?: string | null
          id?: string
          session_id?: string
          started_at?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "attendance_breaks_session_id_fkey"
            columns: ["session_id"]
            isOneToOne: false
            referencedRelation: "attendance_sessions"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "attendance_breaks_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      attendance_location_checks: {
        Row: {
          enforced: boolean
          accuracy_m: number | null
          created_at: string
          distance_m: number | null
          id: string
          latitude: number | null
          longitude: number | null
          office_location_id: string | null
          outcome: string
          radius_m: number | null
          reason: string | null
          session_id: string | null
          user_id: string
          work_mode: Database["public"]["Enums"]["hr_work_mode"] | null
          workspace_id: string | null
        }
        ComputedFields: never
        Insert: {
          enforced?: boolean
          accuracy_m?: number | null
          created_at?: string
          distance_m?: number | null
          id?: string
          latitude?: number | null
          longitude?: number | null
          office_location_id?: string | null
          outcome: string
          radius_m?: number | null
          reason?: string | null
          session_id?: string | null
          user_id: string
          work_mode?: Database["public"]["Enums"]["hr_work_mode"] | null
          workspace_id?: string | null
        }
        Update: {
          enforced?: boolean
          accuracy_m?: number | null
          created_at?: string
          distance_m?: number | null
          id?: string
          latitude?: number | null
          longitude?: number | null
          office_location_id?: string | null
          outcome?: string
          radius_m?: number | null
          reason?: string | null
          session_id?: string | null
          user_id?: string
          work_mode?: Database["public"]["Enums"]["hr_work_mode"] | null
          workspace_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "attendance_location_checks_office_location_id_fkey"
            columns: ["office_location_id"]
            isOneToOne: false
            referencedRelation: "hr_office_locations"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "attendance_location_checks_session_id_fkey"
            columns: ["session_id"]
            isOneToOne: false
            referencedRelation: "attendance_sessions"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "attendance_location_checks_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "attendance_location_checks_workspace_id_fkey"
            columns: ["workspace_id"]
            isOneToOne: false
            referencedRelation: "workspaces"
            referencedColumns: ["id"]
          },
        ]
      }
      attendance_sessions: {
        Row: {
          check_in_accuracy_m: number | null
          check_in_distance_m: number | null
          check_in_latitude: number | null
          check_in_location_checked_at: string | null
          check_in_location_status: string | null
          check_in_longitude: number | null
          check_in_office_location_id: string | null
          check_in_at: string
          check_out_at: string | null
          created_at: string
          id: string
          user_id: string
          work_date: string
          workspace_id: string
        }
        ComputedFields: never
        Insert: {
          check_in_accuracy_m?: number | null
          check_in_distance_m?: number | null
          check_in_latitude?: number | null
          check_in_location_checked_at?: string | null
          check_in_location_status?: string | null
          check_in_longitude?: number | null
          check_in_office_location_id?: string | null
          check_in_at?: string
          check_out_at?: string | null
          created_at?: string
          id?: string
          user_id: string
          work_date: string
          workspace_id: string
        }
        Update: {
          check_in_accuracy_m?: number | null
          check_in_distance_m?: number | null
          check_in_latitude?: number | null
          check_in_location_checked_at?: string | null
          check_in_location_status?: string | null
          check_in_longitude?: number | null
          check_in_office_location_id?: string | null
          check_in_at?: string
          check_out_at?: string | null
          created_at?: string
          id?: string
          user_id?: string
          work_date?: string
          workspace_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "attendance_sessions_check_in_office_location_id_fkey"
            columns: ["check_in_office_location_id"]
            isOneToOne: false
            referencedRelation: "hr_office_locations"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "attendance_sessions_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "attendance_sessions_workspace_id_fkey"
            columns: ["workspace_id"]
            isOneToOne: false
            referencedRelation: "workspaces"
            referencedColumns: ["id"]
          },
        ]
      }
      bug_reports: {
        Row: {
          created_at: string
          description: string
          id: string
          page: string | null
          reported_by: string
          status: string
          steps: string | null
          title: string
          updated_at: string
          workspace_id: string
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          description: string
          id?: string
          page?: string | null
          reported_by?: string
          status?: string
          steps?: string | null
          title: string
          updated_at?: string
          workspace_id: string
        }
        Update: {
          created_at?: string
          description?: string
          id?: string
          page?: string | null
          reported_by?: string
          status?: string
          steps?: string | null
          title?: string
          updated_at?: string
          workspace_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "bug_reports_reported_by_fkey"
            columns: ["reported_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "bug_reports_workspace_id_fkey"
            columns: ["workspace_id"]
            isOneToOne: false
            referencedRelation: "workspaces"
            referencedColumns: ["id"]
          },
        ]
      }
      client_report_settings: {
        Row: {
          auto_delivery: boolean
          client_id: string
          created_at: string
          first_period_start: string
          frequency_days: number
          is_active: boolean
          recipient_authorized_at: string | null
          recipient_authorized_by: string | null
          recipient_email: string | null
          report_format: string
          updated_at: string
          updated_by: string | null
        }
        Insert: never
        Update: never
        Relationships: []
      }
      client_reports: {
        Row: {
          attempts: number
          client_id: string
          created_at: string
          error: string | null
          frequency_days: number
          generated_at: string | null
          generated_by: string | null
          id: string
          period_end: string
          period_start: string
          priorities_note: string | null
          reviewed_at: string | null
          reviewed_by: string | null
          snapshot: Json | null
          status: string
          updates_note: string | null
        }
        Insert: never
        Update: never
        Relationships: []
      }
      clients: {
        Row: {
          contact_email: string | null
          contact_name: string | null
          created_at: string
          created_by: string | null
          id: string
          is_active: boolean
          name: string
          notes: string | null
          updated_at: string
          workspace_id: string
        }
        ComputedFields: never
        Insert: {
          contact_email?: string | null
          contact_name?: string | null
          created_at?: string
          created_by?: string | null
          id?: string
          is_active?: boolean
          name: string
          notes?: string | null
          updated_at?: string
          workspace_id: string
        }
        Update: {
          contact_email?: string | null
          contact_name?: string | null
          created_at?: string
          created_by?: string | null
          id?: string
          is_active?: boolean
          name?: string
          notes?: string | null
          updated_at?: string
          workspace_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "clients_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "clients_workspace_id_fkey"
            columns: ["workspace_id"]
            isOneToOne: false
            referencedRelation: "workspaces"
            referencedColumns: ["id"]
          },
        ]
      }
      daily_reports: {
        Row: {
          accomplishments: string | null
          blockers: string | null
          created_at: string
          evening_snapshot: Json | null
          evening_submitted_at: string | null
          id: string
          linked_task_ids: string[]
          morning_generated_at: string | null
          morning_plan: string | null
          morning_snapshot: Json | null
          morning_submitted_at: string | null
          planned_task_ids: string[]
          report_date: string
          reporter_team: string | null
          reporting_manager_id: string | null
          tasks_blocked: number
          tasks_completed: number
          tasks_in_progress: number
          tomorrow_plan: string | null
          total_hours: number
          updated_at: string
          user_id: string
          work_remaining: string | null
          workspace_id: string
        }
        ComputedFields: never
        Insert: {
          accomplishments?: string | null
          blockers?: string | null
          created_at?: string
          evening_snapshot?: Json | null
          evening_submitted_at?: string | null
          id?: string
          linked_task_ids?: string[]
          morning_generated_at?: string | null
          morning_plan?: string | null
          morning_snapshot?: Json | null
          morning_submitted_at?: string | null
          planned_task_ids?: string[]
          report_date?: string
          reporter_team?: string | null
          reporting_manager_id?: string | null
          tasks_blocked?: number
          tasks_completed?: number
          tasks_in_progress?: number
          tomorrow_plan?: string | null
          total_hours?: number
          updated_at?: string
          user_id?: string
          work_remaining?: string | null
          workspace_id: string
        }
        Update: {
          accomplishments?: string | null
          blockers?: string | null
          created_at?: string
          evening_snapshot?: Json | null
          evening_submitted_at?: string | null
          id?: string
          linked_task_ids?: string[]
          morning_generated_at?: string | null
          morning_plan?: string | null
          morning_snapshot?: Json | null
          morning_submitted_at?: string | null
          planned_task_ids?: string[]
          report_date?: string
          reporter_team?: string | null
          reporting_manager_id?: string | null
          tasks_blocked?: number
          tasks_completed?: number
          tasks_in_progress?: number
          tomorrow_plan?: string | null
          total_hours?: number
          updated_at?: string
          user_id?: string
          work_remaining?: string | null
          workspace_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "daily_reports_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "daily_reports_workspace_id_fkey"
            columns: ["workspace_id"]
            isOneToOne: false
            referencedRelation: "workspaces"
            referencedColumns: ["id"]
          },
        ]
      }
      departments: {
        Row: {
          code: string
          created_at: string
          id: string
          name: string
          sort_order: number
        }
        Insert: {
          code?: string
          created_at?: string
          id?: string
          name?: string
          sort_order?: number
        }
        Update: {
          code?: string
          created_at?: string
          id?: string
          name?: string
          sort_order?: number
        }
        Relationships: [
        ]
      }
      hr_company_wfh_days: {
        Row: {
          created_at: string
          created_by: string | null
          description: string | null
          id: string
          is_active: boolean
          name: string
          updated_at: string
          updated_by: string | null
          wfh_date: string
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          created_by?: string | null
          description?: string | null
          id?: string
          is_active?: boolean
          name: string
          updated_at?: string
          updated_by?: string | null
          wfh_date: string
        }
        Update: {
          created_at?: string
          created_by?: string | null
          description?: string | null
          id?: string
          is_active?: boolean
          name?: string
          updated_at?: string
          updated_by?: string | null
          wfh_date?: string
        }
        Relationships: [
          {
            foreignKeyName: "hr_company_wfh_days_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "hr_company_wfh_days_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      hr_cl_opening_credits: {
        Row: {
          created_at: string
          credit_month: string
          user_id: string
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          credit_month: string
          user_id: string
        }
        Update: {
          created_at?: string
          credit_month?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "hr_cl_opening_credits_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      hr_employee_identity: {
        Row: {
          aadhaar_last4: string | null
          pan_ciphertext: string | null
          pan_key_version: number | null
          pan_last4: string | null
          updated_at: string
          updated_by: string | null
          user_id: string
        }
        ComputedFields: never
        Insert: {
          aadhaar_last4?: string | null
          pan_ciphertext?: string | null
          pan_key_version?: number | null
          pan_last4?: string | null
          updated_at?: string
          updated_by?: string | null
          user_id: string
        }
        Update: {
          aadhaar_last4?: string | null
          pan_ciphertext?: string | null
          pan_key_version?: number | null
          pan_last4?: string | null
          updated_at?: string
          updated_by?: string | null
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "hr_employee_identity_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "hr_employee_identity_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: true
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      hr_employee_profiles: {
        Row: {
          address: string | null
          created_at: string
          date_of_birth: string | null
          employee_code: string
          employment_status: string
          employment_type: string
          gender: string | null
          joining_date: string | null
          personal_email: string | null
          phone: string | null
          photo_path: string | null
          updated_at: string
          updated_by: string | null
          user_id: string
        }
        ComputedFields: never
        Insert: {
          address?: string | null
          created_at?: string
          date_of_birth?: string | null
          employee_code?: string
          employment_status?: string
          employment_type?: string
          gender?: string | null
          joining_date?: string | null
          personal_email?: string | null
          phone?: string | null
          photo_path?: string | null
          updated_at?: string
          updated_by?: string | null
          user_id: string
        }
        Update: {
          address?: string | null
          created_at?: string
          date_of_birth?: string | null
          employee_code?: string
          employment_status?: string
          employment_type?: string
          gender?: string | null
          joining_date?: string | null
          personal_email?: string | null
          phone?: string | null
          photo_path?: string | null
          updated_at?: string
          updated_by?: string | null
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "hr_employee_profiles_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "hr_employee_profiles_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: true
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      hr_geofence_enforcement_changes: {
        Row: {
          accuracy_max_m: number | null
          changed_at: string
          changed_by: string | null
          enabled: boolean
          id: number
          office_location_id: string | null
          office_name: string | null
          radius_m: number | null
          reason: string | null
        }
        ComputedFields: never
        Insert: {
          accuracy_max_m?: number | null
          changed_at?: string
          changed_by?: string | null
          enabled: boolean
          id?: number
          office_location_id?: string | null
          office_name?: string | null
          radius_m?: number | null
          reason?: string | null
        }
        Update: {
          accuracy_max_m?: number | null
          changed_at?: string
          changed_by?: string | null
          enabled?: boolean
          id?: number
          office_location_id?: string | null
          office_name?: string | null
          radius_m?: number | null
          reason?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "hr_geofence_enforcement_changes_changed_by_fkey"
            columns: ["changed_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "hr_geofence_enforcement_changes_office_location_id_fkey"
            columns: ["office_location_id"]
            isOneToOne: false
            referencedRelation: "hr_office_locations"
            referencedColumns: ["id"]
          },
        ]
      }
      hr_geofence_policy: {
        Row: {
          enforcement_changed_at: string | null
          enforcement_changed_by: string | null
          enforcement_enabled: boolean
          enforcement_reason: string | null
          gps_accuracy_max_m: number
          id: boolean
          location_retention_days: number
          updated_at: string
          updated_by: string | null
        }
        ComputedFields: never
        Insert: {
          enforcement_changed_at?: string | null
          enforcement_changed_by?: string | null
          enforcement_enabled?: boolean
          enforcement_reason?: string | null
          gps_accuracy_max_m?: number
          id?: boolean
          location_retention_days?: number
          updated_at?: string
          updated_by?: string | null
        }
        Update: {
          enforcement_changed_at?: string | null
          enforcement_changed_by?: string | null
          enforcement_enabled?: boolean
          enforcement_reason?: string | null
          gps_accuracy_max_m?: number
          id?: boolean
          location_retention_days?: number
          updated_at?: string
          updated_by?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "hr_geofence_policy_enforcement_changed_by_fkey"
            columns: ["enforcement_changed_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "hr_geofence_policy_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      hr_hybrid_remote_days: {
        Row: {
          created_at: string
          created_by: string | null
          user_id: string
          weekday: number
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          created_by?: string | null
          user_id: string
          weekday: number
        }
        Update: {
          created_at?: string
          created_by?: string | null
          user_id?: string
          weekday?: number
        }
        Relationships: [
          {
            foreignKeyName: "hr_hybrid_remote_days_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "hr_hybrid_remote_days_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      hr_leave_allowances: {
        Row: {
          days: number
          leave_type: Database["public"]["Enums"]["hr_leave_type"]
          updated_at: string
          updated_by: string | null
          user_id: string
          year: number
        }
        ComputedFields: never
        Insert: {
          days: number
          leave_type: Database["public"]["Enums"]["hr_leave_type"]
          updated_at?: string
          updated_by?: string | null
          user_id: string
          year: number
        }
        Update: {
          days?: number
          leave_type?: Database["public"]["Enums"]["hr_leave_type"]
          updated_at?: string
          updated_by?: string | null
          user_id?: string
          year?: number
        }
        Relationships: [
          {
            foreignKeyName: "hr_leave_allowances_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "hr_leave_allowances_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      hr_leave_applications: {
        Row: {
          created_at: string
          decided_at: string | null
          decided_by: string | null
          end_date: string
          id: string
          leave_type: Database["public"]["Enums"]["hr_leave_type"]
          reason: string
          rejection_reason: string | null
          start_date: string
          status: Database["public"]["Enums"]["hr_leave_status"]
          updated_at: string
          user_id: string
          working_days: number
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          decided_at?: string | null
          decided_by?: string | null
          end_date: string
          id?: string
          leave_type: Database["public"]["Enums"]["hr_leave_type"]
          reason: string
          rejection_reason?: string | null
          start_date: string
          status?: Database["public"]["Enums"]["hr_leave_status"]
          updated_at?: string
          user_id: string
          working_days: number
        }
        Update: {
          created_at?: string
          decided_at?: string | null
          decided_by?: string | null
          end_date?: string
          id?: string
          leave_type?: Database["public"]["Enums"]["hr_leave_type"]
          reason?: string
          rejection_reason?: string | null
          start_date?: string
          status?: Database["public"]["Enums"]["hr_leave_status"]
          updated_at?: string
          user_id?: string
          working_days?: number
        }
        Relationships: [
          {
            foreignKeyName: "hr_leave_applications_decided_by_fkey"
            columns: ["decided_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "hr_leave_applications_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      hr_leave_email_log: {
        Row: {
          application_id: string
          created_at: string
          email_type: string
          error: string | null
          id: string
          status: string
        }
        ComputedFields: never
        Insert: {
          application_id: string
          created_at?: string
          email_type: string
          error?: string | null
          id?: string
          status: string
        }
        Update: {
          application_id?: string
          created_at?: string
          email_type?: string
          error?: string | null
          id?: string
          status?: string
        }
        Relationships: [
          {
            foreignKeyName: "hr_leave_email_log_application_id_fkey"
            columns: ["application_id"]
            isOneToOne: false
            referencedRelation: "hr_leave_applications"
            referencedColumns: ["id"]
          },
        ]
      }
      hr_leave_policies: {
        Row: {
          annual_allowance: number | null
          is_paid: boolean
          label: string
          leave_type: Database["public"]["Enums"]["hr_leave_type"]
          updated_at: string
          updated_by: string | null
          uses_balance: boolean
        }
        ComputedFields: never
        Insert: {
          annual_allowance?: number | null
          is_paid: boolean
          label: string
          leave_type: Database["public"]["Enums"]["hr_leave_type"]
          updated_at?: string
          updated_by?: string | null
          uses_balance: boolean
        }
        Update: {
          annual_allowance?: number | null
          is_paid?: boolean
          label?: string
          leave_type?: Database["public"]["Enums"]["hr_leave_type"]
          updated_at?: string
          updated_by?: string | null
          uses_balance?: boolean
        }
        Relationships: [
          {
            foreignKeyName: "hr_leave_policies_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      hr_office_locations: {
        Row: {
          created_at: string
          created_by: string | null
          id: string
          is_active: boolean
          latitude: number
          longitude: number
          name: string
          radius_m: number
          updated_at: string
          updated_by: string | null
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          created_by?: string | null
          id?: string
          is_active?: boolean
          latitude: number
          longitude: number
          name: string
          radius_m?: number
          updated_at?: string
          updated_by?: string | null
        }
        Update: {
          created_at?: string
          created_by?: string | null
          id?: string
          is_active?: boolean
          latitude?: number
          longitude?: number
          name?: string
          radius_m?: number
          updated_at?: string
          updated_by?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "hr_office_locations_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "hr_office_locations_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      hr_public_holidays: {
        Row: {
          created_at: string
          created_by: string | null
          description: string | null
          holiday_date: string
          id: string
          is_active: boolean
          name: string
          updated_at: string
          updated_by: string | null
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          created_by?: string | null
          description?: string | null
          holiday_date: string
          id?: string
          is_active?: boolean
          name: string
          updated_at?: string
          updated_by?: string | null
        }
        Update: {
          created_at?: string
          created_by?: string | null
          description?: string | null
          holiday_date?: string
          id?: string
          is_active?: boolean
          name?: string
          updated_at?: string
          updated_by?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "hr_public_holidays_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "hr_public_holidays_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      hr_settings: {
        Row: {
          break_allowance_minutes: number
          cl_credits_start_month: string
          id: boolean
          scheduled_minutes: number
          timezone: string
          updated_at: string
          updated_by: string | null
          weekly_off_days: number[]
        }
        ComputedFields: never
        Insert: {
          break_allowance_minutes?: number
          cl_credits_start_month?: string
          id?: boolean
          scheduled_minutes?: number
          timezone?: string
          updated_at?: string
          updated_by?: string | null
          weekly_off_days?: number[]
        }
        Update: {
          break_allowance_minutes?: number
          cl_credits_start_month?: string
          id?: boolean
          scheduled_minutes?: number
          timezone?: string
          updated_at?: string
          updated_by?: string | null
          weekly_off_days?: number[]
        }
        Relationships: [
          {
            foreignKeyName: "hr_settings_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      hr_work_arrangements: {
        Row: {
          created_at: string
          created_by: string | null
          effective_from: string
          id: string
          updated_at: string
          updated_by: string | null
          user_id: string
          work_mode: Database["public"]["Enums"]["hr_work_mode"]
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          created_by?: string | null
          effective_from: string
          id?: string
          updated_at?: string
          updated_by?: string | null
          user_id: string
          work_mode?: Database["public"]["Enums"]["hr_work_mode"]
        }
        Update: {
          created_at?: string
          created_by?: string | null
          effective_from?: string
          id?: string
          updated_at?: string
          updated_by?: string | null
          user_id?: string
          work_mode?: Database["public"]["Enums"]["hr_work_mode"]
        }
        Relationships: [
          {
            foreignKeyName: "hr_work_arrangements_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "hr_work_arrangements_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "hr_work_arrangements_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      meeting_links: {
        Row: {
          created_at: string
          created_by: string | null
          description: string | null
          ends_at: string | null
          id: string
          is_active: boolean
          kind: string
          meeting_date: string | null
          schedule: string | null
          sort_order: number
          starts_at: string | null
          team: string | null
          title: string
          updated_at: string
          url: string
          workspace_id: string
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          created_by?: string | null
          description?: string | null
          ends_at?: string | null
          id?: string
          is_active?: boolean
          kind?: string
          meeting_date?: string | null
          schedule?: string | null
          sort_order?: number
          starts_at?: string | null
          team?: string | null
          title: string
          updated_at?: string
          url: string
          workspace_id: string
        }
        Update: {
          created_at?: string
          created_by?: string | null
          description?: string | null
          ends_at?: string | null
          id?: string
          is_active?: boolean
          kind?: string
          meeting_date?: string | null
          schedule?: string | null
          sort_order?: number
          starts_at?: string | null
          team?: string | null
          title?: string
          updated_at?: string
          url?: string
          workspace_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "meeting_links_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "meeting_links_workspace_id_fkey"
            columns: ["workspace_id"]
            isOneToOne: false
            referencedRelation: "workspaces"
            referencedColumns: ["id"]
          },
        ]
      }
      meeting_participants: {
        Row: {
          added_at: string
          added_by: string | null
          meeting_link_id: string
          user_id: string
        }
        ComputedFields: never
        Insert: {
          added_at?: string
          added_by?: string | null
          meeting_link_id: string
          user_id: string
        }
        Update: {
          added_at?: string
          added_by?: string | null
          meeting_link_id?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "meeting_participants_added_by_fkey"
            columns: ["added_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "meeting_participants_meeting_link_id_fkey"
            columns: ["meeting_link_id"]
            isOneToOne: false
            referencedRelation: "meeting_links"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "meeting_participants_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      meeting_records: {
        Row: {
          agenda: string | null
          created_at: string
          created_by: string | null
          decisions: string | null
          follow_up_task_ids: string[]
          id: string
          meeting_date: string
          meeting_link_id: string
          notes: string | null
          status: string
          updated_at: string
          workspace_id: string
        }
        ComputedFields: never
        Insert: {
          agenda?: string | null
          created_at?: string
          created_by?: string | null
          decisions?: string | null
          follow_up_task_ids?: string[]
          id?: string
          meeting_date: string
          meeting_link_id: string
          notes?: string | null
          status?: string
          updated_at?: string
          workspace_id: string
        }
        Update: {
          agenda?: string | null
          created_at?: string
          created_by?: string | null
          decisions?: string | null
          follow_up_task_ids?: string[]
          id?: string
          meeting_date?: string
          meeting_link_id?: string
          notes?: string | null
          status?: string
          updated_at?: string
          workspace_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "meeting_records_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "meeting_records_meeting_link_id_fkey"
            columns: ["meeting_link_id"]
            isOneToOne: false
            referencedRelation: "meeting_links"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "meeting_records_workspace_id_fkey"
            columns: ["workspace_id"]
            isOneToOne: false
            referencedRelation: "workspaces"
            referencedColumns: ["id"]
          },
        ]
      }
      push_subscriptions: {
        Row: {
          auth: string
          created_at: string
          endpoint: string
          failure_count: number
          id: string
          last_success_at: string | null
          p256dh: string
          user_agent: string | null
          user_id: string
        }
        ComputedFields: never
        Insert: {
          auth: string
          created_at?: string
          endpoint: string
          failure_count?: number
          id?: string
          last_success_at?: string | null
          p256dh: string
          user_agent?: string | null
          user_id: string
        }
        Update: {
          auth?: string
          created_at?: string
          endpoint?: string
          failure_count?: number
          id?: string
          last_success_at?: string | null
          p256dh?: string
          user_agent?: string | null
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "push_subscriptions_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      notifications: {
        Row: {
          created_at: string
          dedupe_key: string | null
          id: string
          is_read: boolean
          meeting_link_id: string | null
          message: string | null
          project_id: string | null
          push_sent_at: string | null
          read_at: string | null
          reminder_date: string | null
          task_id: string | null
          title: string
          type: Database["public"]["Enums"]["notification_type"]
          user_id: string
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          dedupe_key?: string | null
          id?: string
          is_read?: boolean
          meeting_link_id?: string | null
          message?: string | null
          project_id?: string | null
          push_sent_at?: string | null
          read_at?: string | null
          reminder_date?: string | null
          task_id?: string | null
          title: string
          type: Database["public"]["Enums"]["notification_type"]
          user_id: string
        }
        Update: {
          created_at?: string
          dedupe_key?: string | null
          id?: string
          is_read?: boolean
          meeting_link_id?: string | null
          message?: string | null
          project_id?: string | null
          push_sent_at?: string | null
          read_at?: string | null
          reminder_date?: string | null
          task_id?: string | null
          title?: string
          type?: Database["public"]["Enums"]["notification_type"]
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "notifications_project_id_fkey"
            columns: ["project_id"]
            isOneToOne: false
            referencedRelation: "projects"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "notifications_task_id_fkey"
            columns: ["task_id"]
            isOneToOne: false
            referencedRelation: "tasks"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "notifications_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      profiles: {
        Row: {
          avatar_url: string | null
          created_at: string
          department: string | null
          department_id: string | null
          email: string | null
          full_name: string | null
          id: string
          is_active: boolean
          job_title: string | null
          manager_id: string | null
          role: Database["public"]["Enums"]["user_role"]
          team: string | null
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          avatar_url?: string | null
          created_at?: string
          department?: string | null
          department_id?: string | null
          email?: string | null
          full_name?: string | null
          id: string
          is_active?: boolean
          job_title?: string | null
          manager_id?: string | null
          role?: Database["public"]["Enums"]["user_role"]
          team?: string | null
          updated_at?: string
        }
        Update: {
          avatar_url?: string | null
          created_at?: string
          department?: string | null
          department_id?: string | null
          email?: string | null
          full_name?: string | null
          id?: string
          is_active?: boolean
          job_title?: string | null
          manager_id?: string | null
          role?: Database["public"]["Enums"]["user_role"]
          team?: string | null
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "profiles_manager_id_fkey"
            columns: ["manager_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      project_collaborators: {
        Row: {
          granted_at: string
          granted_by: string | null
          project_id: string
          user_id: string
        }
        ComputedFields: never
        Insert: {
          granted_at?: string
          granted_by?: string | null
          project_id: string
          user_id: string
        }
        Update: {
          granted_at?: string
          granted_by?: string | null
          project_id?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "project_collaborators_granted_by_fkey"
            columns: ["granted_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "project_collaborators_project_id_fkey"
            columns: ["project_id"]
            isOneToOne: false
            referencedRelation: "projects"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "project_collaborators_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      projects: {
        Row: {
          client_id: string | null
          client_name: string | null
          created_at: string
          created_by: string | null
          description: string | null
          due_date: string | null
          id: string
          is_default: boolean
          name: string
          owner_id: string | null
          priority: Database["public"]["Enums"]["priority_level"]
          start_date: string | null
          status: Database["public"]["Enums"]["project_status"]
          updated_at: string
          workspace_id: string
        }
        ComputedFields: never
        Insert: {
          client_id?: string | null
          client_name?: string | null
          created_at?: string
          created_by?: string | null
          description?: string | null
          due_date?: string | null
          id?: string
          is_default?: boolean
          name: string
          owner_id?: string | null
          priority?: Database["public"]["Enums"]["priority_level"]
          start_date?: string | null
          status?: Database["public"]["Enums"]["project_status"]
          updated_at?: string
          workspace_id: string
        }
        Update: {
          client_id?: string | null
          client_name?: string | null
          created_at?: string
          created_by?: string | null
          description?: string | null
          due_date?: string | null
          id?: string
          is_default?: boolean
          name?: string
          owner_id?: string | null
          priority?: Database["public"]["Enums"]["priority_level"]
          start_date?: string | null
          status?: Database["public"]["Enums"]["project_status"]
          updated_at?: string
          workspace_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "projects_client_id_fkey"
            columns: ["client_id"]
            isOneToOne: false
            referencedRelation: "clients"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "projects_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "projects_owner_id_fkey"
            columns: ["owner_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "projects_workspace_id_fkey"
            columns: ["workspace_id"]
            isOneToOne: false
            referencedRelation: "workspaces"
            referencedColumns: ["id"]
          },
        ]
      }
      recurring_schedules: {
        Row: {
          assignee_ids: string[]
          created_at: string
          created_by: string
          day_of_month: number | null
          days_of_week: number[] | null
          description: string | null
          end_date: string | null
          id: string
          primary_assignee_id: string | null
          priority: Database["public"]["Enums"]["priority_level"] | null
          project_id: string
          recurrence_type: Database["public"]["Enums"]["recurrence_type"]
          scheduled_time: string
          start_date: string
          status: Database["public"]["Enums"]["recurring_schedule_status"]
          task_type: Database["public"]["Enums"]["task_type"]
          title: string
          updated_at: string
          workspace_id: string
        }
        ComputedFields: never
        Insert: {
          assignee_ids: string[]
          created_at?: string
          created_by: string
          day_of_month?: number | null
          days_of_week?: number[] | null
          description?: string | null
          end_date?: string | null
          id?: string
          primary_assignee_id?: string | null
          priority?: Database["public"]["Enums"]["priority_level"] | null
          project_id: string
          recurrence_type: Database["public"]["Enums"]["recurrence_type"]
          scheduled_time: string
          start_date: string
          status?: Database["public"]["Enums"]["recurring_schedule_status"]
          task_type?: Database["public"]["Enums"]["task_type"]
          title: string
          updated_at?: string
          workspace_id: string
        }
        Update: {
          assignee_ids?: string[]
          created_at?: string
          created_by?: string
          day_of_month?: number | null
          days_of_week?: number[] | null
          description?: string | null
          end_date?: string | null
          id?: string
          primary_assignee_id?: string | null
          priority?: Database["public"]["Enums"]["priority_level"] | null
          project_id?: string
          recurrence_type?: Database["public"]["Enums"]["recurrence_type"]
          scheduled_time?: string
          start_date?: string
          status?: Database["public"]["Enums"]["recurring_schedule_status"]
          task_type?: Database["public"]["Enums"]["task_type"]
          title?: string
          updated_at?: string
          workspace_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "recurring_schedules_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "recurring_schedules_project_id_fkey"
            columns: ["project_id"]
            isOneToOne: false
            referencedRelation: "projects"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "recurring_schedules_workspace_id_fkey"
            columns: ["workspace_id"]
            isOneToOne: false
            referencedRelation: "workspaces"
            referencedColumns: ["id"]
          },
        ]
      }
      task_publications: {
        Row: {
          assignee_id: string | null
          created_at: string
          created_by: string | null
          destination: Database["public"]["Enums"]["publish_destination"]
          id: string
          is_required: boolean
          published_at: string | null
          published_by: string | null
          published_url: string | null
          scheduled_at: string | null
          task_id: string | null
          updated_at: string
          verified_at: string | null
          verified_by: string | null
          work_item_id: string
        }
        Insert: {
          assignee_id?: string | null
          created_at?: string
          created_by?: string | null
          destination?: Database["public"]["Enums"]["publish_destination"]
          id?: string
          is_required?: boolean
          published_at?: string | null
          published_by?: string | null
          published_url?: string | null
          scheduled_at?: string | null
          task_id?: string | null
          updated_at?: string
          verified_at?: string | null
          verified_by?: string | null
          work_item_id?: string
        }
        Update: {
          assignee_id?: string | null
          created_at?: string
          created_by?: string | null
          destination?: Database["public"]["Enums"]["publish_destination"]
          id?: string
          is_required?: boolean
          published_at?: string | null
          published_by?: string | null
          published_url?: string | null
          scheduled_at?: string | null
          task_id?: string | null
          updated_at?: string
          verified_at?: string | null
          verified_by?: string | null
          work_item_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "task_publications_work_item_id_fkey"
            columns: ["work_item_id"]
            isOneToOne: false
            referencedRelation: "tasks"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "task_publications_task_id_fkey"
            columns: ["task_id"]
            isOneToOne: false
            referencedRelation: "tasks"
            referencedColumns: ["id"]
          },
        ]
      }
      task_assignees: {
        Row: {
          assigned_at: string
          assigned_by: string | null
          id: string
          is_primary: boolean
          task_id: string
          user_id: string
        }
        ComputedFields: never
        Insert: {
          assigned_at?: string
          assigned_by?: string | null
          id?: string
          is_primary?: boolean
          task_id: string
          user_id: string
        }
        Update: {
          assigned_at?: string
          assigned_by?: string | null
          id?: string
          is_primary?: boolean
          task_id?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "task_assignees_assigned_by_fkey"
            columns: ["assigned_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "task_assignees_task_id_fkey"
            columns: ["task_id"]
            isOneToOne: false
            referencedRelation: "tasks"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "task_assignees_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      task_attachments: {
        Row: {
          created_at: string
          description: string | null
          expired_at: string | null
          expires_at: string | null
          kind: string
          storage_path: string | null
          submission_id: string | null
          file_name: string
          file_size: number | null
          file_type: string | null
          file_url: string
          id: string
          task_id: string
          uploaded_by: string | null
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          description?: string | null
          expired_at?: string | null
          expires_at?: string | null
          kind?: string
          storage_path?: string | null
          submission_id?: string | null
          file_name: string
          file_size?: number | null
          file_type?: string | null
          file_url: string
          id?: string
          task_id: string
          uploaded_by?: string | null
        }
        Update: {
          created_at?: string
          description?: string | null
          expired_at?: string | null
          expires_at?: string | null
          kind?: string
          storage_path?: string | null
          submission_id?: string | null
          file_name?: string
          file_size?: number | null
          file_type?: string | null
          file_url?: string
          id?: string
          task_id?: string
          uploaded_by?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "task_attachments_task_id_fkey"
            columns: ["task_id"]
            isOneToOne: false
            referencedRelation: "tasks"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "task_attachments_uploaded_by_fkey"
            columns: ["uploaded_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      task_comments: {
        Row: {
          comment: string
          created_at: string
          id: string
          task_id: string
          updated_at: string
          user_id: string | null
        }
        ComputedFields: never
        Insert: {
          comment: string
          created_at?: string
          id?: string
          task_id: string
          updated_at?: string
          user_id?: string | null
        }
        Update: {
          comment?: string
          created_at?: string
          id?: string
          task_id?: string
          updated_at?: string
          user_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "task_comments_task_id_fkey"
            columns: ["task_id"]
            isOneToOne: false
            referencedRelation: "tasks"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "task_comments_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      task_dependencies: {
        Row: {
          created_at: string
          dependency_type: Database["public"]["Enums"]["dependency_type"]
          depends_on_task_id: string
          id: string
          task_id: string
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          dependency_type?: Database["public"]["Enums"]["dependency_type"]
          depends_on_task_id: string
          id?: string
          task_id: string
        }
        Update: {
          created_at?: string
          dependency_type?: Database["public"]["Enums"]["dependency_type"]
          depends_on_task_id?: string
          id?: string
          task_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "task_dependencies_depends_on_task_id_fkey"
            columns: ["depends_on_task_id"]
            isOneToOne: false
            referencedRelation: "tasks"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "task_dependencies_task_id_fkey"
            columns: ["task_id"]
            isOneToOne: false
            referencedRelation: "tasks"
            referencedColumns: ["id"]
          },
        ]
      }
      task_status_history: {
        Row: {
          backfilled: boolean
          changed_at: string
          changed_by: string | null
          from_status: Database["public"]["Enums"]["task_status"] | null
          id: number
          task_id: string
          to_status: Database["public"]["Enums"]["task_status"]
        }
        Insert: {
          backfilled?: boolean
          changed_at?: string
          changed_by?: string | null
          from_status?: Database["public"]["Enums"]["task_status"] | null
          id?: number
          task_id?: string
          to_status?: Database["public"]["Enums"]["task_status"]
        }
        Update: {
          backfilled?: boolean
          changed_at?: string
          changed_by?: string | null
          from_status?: Database["public"]["Enums"]["task_status"] | null
          id?: number
          task_id?: string
          to_status?: Database["public"]["Enums"]["task_status"]
        }
        Relationships: [
          {
            foreignKeyName: "task_status_history_task_id_fkey"
            columns: ["task_id"]
            isOneToOne: false
            referencedRelation: "tasks"
            referencedColumns: ["id"]
          },
        ]
      }
      tasks: {
        Row: {
          actual_hours: number
          completed_at: string | null
          created_at: string
          created_by: string | null
          department_id: string | null
          description: string | null
          due_at: string | null
          due_date: string | null
          estimated_hours: number | null
          id: string
          occurrence_date: string | null
          parent_task_id: string | null
          priority: Database["public"]["Enums"]["priority_level"] | null
          progress: number
          project_id: string
          recurring_schedule_id: string | null
          scheduled_date: string | null
          scheduled_time: string | null
          stage_kind: Database["public"]["Enums"]["workflow_stage_kind"] | null
          start_date: string | null
          status: Database["public"]["Enums"]["task_status"]
          task_type: Database["public"]["Enums"]["task_type"]
          title: string
          updated_at: string
          workflow_type: Database["public"]["Enums"]["workflow_type"]
          workspace_id: string
        }
        ComputedFields: never
        Insert: {
          actual_hours?: number
          completed_at?: string | null
          created_at?: string
          created_by?: string | null
          department_id?: string | null
          description?: string | null
          due_at?: string | null
          due_date?: string | null
          estimated_hours?: number | null
          id?: string
          occurrence_date?: string | null
          parent_task_id?: string | null
          priority?: Database["public"]["Enums"]["priority_level"] | null
          progress?: number
          project_id: string
          recurring_schedule_id?: string | null
          scheduled_date?: string | null
          scheduled_time?: string | null
          stage_kind?: Database["public"]["Enums"]["workflow_stage_kind"] | null
          start_date?: string | null
          status?: Database["public"]["Enums"]["task_status"]
          task_type?: Database["public"]["Enums"]["task_type"]
          title: string
          updated_at?: string
          workflow_type?: Database["public"]["Enums"]["workflow_type"]
          workspace_id: string
        }
        Update: {
          actual_hours?: number
          completed_at?: string | null
          created_at?: string
          created_by?: string | null
          department_id?: string | null
          description?: string | null
          due_at?: string | null
          due_date?: string | null
          estimated_hours?: number | null
          id?: string
          occurrence_date?: string | null
          parent_task_id?: string | null
          priority?: Database["public"]["Enums"]["priority_level"] | null
          progress?: number
          project_id?: string
          recurring_schedule_id?: string | null
          scheduled_date?: string | null
          scheduled_time?: string | null
          stage_kind?: Database["public"]["Enums"]["workflow_stage_kind"] | null
          start_date?: string | null
          status?: Database["public"]["Enums"]["task_status"]
          task_type?: Database["public"]["Enums"]["task_type"]
          title?: string
          updated_at?: string
          workflow_type?: Database["public"]["Enums"]["workflow_type"]
          workspace_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "tasks_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tasks_parent_task_id_fkey"
            columns: ["parent_task_id"]
            isOneToOne: false
            referencedRelation: "tasks"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tasks_project_id_fkey"
            columns: ["project_id"]
            isOneToOne: false
            referencedRelation: "projects"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tasks_recurring_schedule_id_fkey"
            columns: ["recurring_schedule_id"]
            isOneToOne: false
            referencedRelation: "recurring_schedules"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tasks_workspace_id_fkey"
            columns: ["workspace_id"]
            isOneToOne: false
            referencedRelation: "workspaces"
            referencedColumns: ["id"]
          },
        ]
      }
      time_entries: {
        Row: {
          created_at: string
          description: string | null
          duration_minutes: number | null
          ended_at: string | null
          id: string
          started_at: string
          task_id: string
          user_id: string
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          description?: string | null
          duration_minutes?: number | null
          ended_at?: string | null
          id?: string
          started_at?: string
          task_id: string
          user_id?: string
        }
        Update: {
          created_at?: string
          description?: string | null
          duration_minutes?: number | null
          ended_at?: string | null
          id?: string
          started_at?: string
          task_id?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "time_entries_task_id_fkey"
            columns: ["task_id"]
            isOneToOne: false
            referencedRelation: "tasks"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "time_entries_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      workspace_members: {
        Row: {
          can_create_clients_projects: boolean
          can_create_projects: boolean
          created_at: string
          id: string
          user_id: string
          workspace_id: string
        }
        ComputedFields: never
        Insert: {
          can_create_clients_projects?: boolean
          can_create_projects?: boolean
          created_at?: string
          id?: string
          user_id: string
          workspace_id: string
        }
        Update: {
          can_create_clients_projects?: boolean
          can_create_projects?: boolean
          created_at?: string
          id?: string
          user_id?: string
          workspace_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "workspace_members_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "workspace_members_workspace_id_fkey"
            columns: ["workspace_id"]
            isOneToOne: false
            referencedRelation: "workspaces"
            referencedColumns: ["id"]
          },
        ]
      }
      workspaces: {
        Row: {
          created_at: string
          created_by: string | null
          description: string | null
          id: string
          is_personal: boolean
          name: string
          timezone: string
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          created_by?: string | null
          description?: string | null
          id?: string
          is_personal?: boolean
          name: string
          timezone?: string
          updated_at?: string
        }
        Update: {
          created_at?: string
          created_by?: string | null
          description?: string | null
          id?: string
          is_personal?: boolean
          name?: string
          timezone?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "workspaces_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
    }
    Views: {
      task_status_segments: {
        Row: {
          changed_by: string | null
          ended_at: string | null
          from_status: Database["public"]["Enums"]["task_status"] | null
          started_at: string | null
          status: Database["public"]["Enums"]["task_status"] | null
          task_id: string | null
        }
        Relationships: []
      }
    }
    Functions: {
      company_department_task_counts: {
        Args: { p_range_from?: string; p_range_to?: string; p_timezone: string; p_workspace_ids: string[] }
        Returns: {
          completed: number
          department: string
          total: number
        }[]
      }
      company_employee_task_counts: {
        Args: { p_range_from?: string; p_range_to?: string; p_timezone: string; p_today: string; p_workspace_ids: string[] }
        Returns: {
          blocked: number
          completed: number
          in_progress: number
          overdue: number
          pending: number
          total: number
          user_id: string
        }[]
      }
      company_project_task_counts: {
        Args: { p_range_from?: string; p_range_to?: string; p_timezone: string; p_today: string; p_workspace_ids: string[] }
        Returns: {
          assignees: string[] | null
          blocked: number
          completed: number
          in_progress: number
          last_update: string | null
          next_due: string | null
          overdue: number
          pending: number
          project_id: string
          total: number
        }[]
      }
      company_task_status_counts: {
        Args: { p_today: string; p_workspace_ids: string[] }
        Returns: {
          blocked: number
          completed: number
          in_progress: number
          overdue: number
          pending: number
          total: number
        }[]
      }
      attendance_check_out: { Args: Record<PropertyKey, never>; Returns: string }
      attendance_end_break: { Args: Record<PropertyKey, never>; Returns: string }
      attendance_start_break: { Args: Record<PropertyKey, never>; Returns: string }
      create_task: {
        Args: {
          p_assignee_ids: string[]
          p_description?: string
          p_due_date?: string
          p_estimated_hours?: number
          p_parent_task_id?: string
          p_primary_assignee_id?: string
          p_priority?: Database["public"]["Enums"]["priority_level"]
          p_project_id: string
          p_scheduled_date?: string
          p_start_date?: string
          p_status?: Database["public"]["Enums"]["task_status"]
          p_task_type?: Database["public"]["Enums"]["task_type"]
          p_title: string
        }
        Returns: string
      }
      create_work_item: {
        Args: {
          p_department_id?: string
          p_description?: string
          p_due_date?: string
          p_owner_id: string
          p_priority?: Database["public"]["Enums"]["priority_level"]
          p_project_id: string
          p_publications?: Json
          p_stages?: Json
          p_title: string
          p_workflow_type: Database["public"]["Enums"]["workflow_type"]
        }
        Returns: string
      }
      create_workflow_task: {
        Args: {
          p_assignee_ids: string[]
          p_department_id?: string
          p_description?: string
          p_due_date?: string
          p_parent_task_id?: string
          p_primary_assignee_id?: string
          p_priority?: Database["public"]["Enums"]["priority_level"]
          p_project_id: string
          p_stage_kind?: Database["public"]["Enums"]["workflow_stage_kind"]
          p_title: string
          p_workflow_type?: Database["public"]["Enums"]["workflow_type"]
        }
        Returns: string
      }
      add_verification_attachments: {
        Args: { p_items: Json; p_retention_hours?: number; p_submission: string; p_task: string }
        Returns: number
      }
      handover_work_item: { Args: { p_work_item: string }; Returns: number }
      mark_verification_attachments_expired: { Args: { p_ids: string[] }; Returns: number }
      verification_cleanup_candidates: {
        Args: { p_limit?: number; p_orphan_hours?: number }
        Returns: { attachment_id: string | null; storage_path: string }[]
      }
      list_workflow_assignable_employees: {
        Args: never
        Returns: { department_id: string | null; full_name: string | null; id: string }[]
      }
      mark_publication_published: {
        Args: { p_publication: string; p_published_at?: string; p_url?: string }
        Returns: undefined
      }
      verify_publication: { Args: { p_publication: string }; Returns: boolean }
      provision_personal_workspace: {
        Args: { p_name?: string; p_operational_manager_id: string }
        Returns: string
      }
      daily_report_submissions: {
        Args: { p_from: string; p_to: string }
        Returns: {
          report_date: string
          user_id: string
          employee_name: string | null
          team: string | null
          manager_id: string | null
          manager_name: string | null
          morning_submitted_at: string | null
          evening_submitted_at: string | null
          status: string
        }[]
      }
      daily_tracking: {
        Args: { p_workspace_id: string }
        Returns: {
          assigned_at: string | null
          client_name: string | null
          completed_at: string | null
          due_date: string | null
          evening_submitted_at: string | null
          morning_generated_at: string | null
          morning_status: string | null
          priority: string | null
          project_name: string | null
          scheduled_date: string | null
          status: string | null
          task_id: string
          title: string
          tracking: string
          user_id: string
        }[]
      }
      generate_client_reports_now: { Args: { p_client_id: string }; Returns: number }
      generate_first_occurrence: { Args: { p_schedule_id: string }; Returns: number }
      get_client_contacts: {
        Args: { p_workspace_id: string }
        Returns: {
          contact_email: string
          contact_name: string
          id: string
        }[]
      }
      hr_apply_leave: { Args: { p_end: string; p_reason: string; p_start: string; p_type: Database["public"]["Enums"]["hr_leave_type"] }; Returns: string }
      hr_cancel_leave: { Args: { p_id: string }; Returns: undefined }
      hr_cl_credits: {
        Args: { p_user_id?: string }
        Returns: {
          credit_month: string
          expires_on: string
          status: string
        }[]
      }
      hr_decide_leave: { Args: { p_approve: boolean; p_id: string; p_rejection_reason?: string }; Returns: undefined }
      hr_leave_balance: {
        Args: { p_user_id?: string; p_year?: number }
        Returns: {
          allowance: number
          approved: number
          available: number
          leave_type: Database["public"]["Enums"]["hr_leave_type"]
          pending: number
        }[]
      }
      hr_log_pan_reveal: { Args: { p_reason: string; p_user_id: string }; Returns: undefined }
      hr_record_leave: { Args: { p_end: string; p_reason: string; p_start: string; p_type: Database["public"]["Enums"]["hr_leave_type"]; p_user_id: string }; Returns: string }
      hr_set_employee_code: { Args: { p_employee_code: string; p_user_id: string }; Returns: undefined }
      hr_set_hybrid_remote_days: { Args: { p_user_id: string; p_weekdays: number[] }; Returns: undefined }
      attendance_check_in_requirement: { Args: { p_workspace_id: string }; Returns: Json }
      attendance_check_in_with_location: {
        Args: { p_accuracy_m: number | null; p_latitude: number | null; p_location_error: string | null; p_longitude: number | null; p_workspace_id: string }
        Returns: Json
      }
      hr_cancel_company_wfh_day: { Args: { p_id: string }; Returns: undefined }
      hr_save_company_wfh_day: { Args: { p_date: string; p_description?: string; p_id?: string; p_name: string }; Returns: string }
      hr_save_office_location: { Args: { p_id?: string; p_latitude: number; p_longitude: number; p_name: string; p_radius_m?: number }; Returns: string }
      hr_set_office_location_active: { Args: { p_active: boolean; p_id: string }; Returns: undefined }
      hr_set_geofence_enforcement: { Args: { p_enabled: boolean; p_reason?: string }; Returns: Json }
      hr_set_work_arrangement: { Args: { p_effective_from?: string; p_user_id: string; p_work_mode: Database["public"]["Enums"]["hr_work_mode"] }; Returns: string }
      hr_set_identity: { Args: { p_aadhaar_last4: string; p_pan_ciphertext: string; p_pan_key_version: number; p_pan_last4: string; p_update_aadhaar: boolean; p_update_pan: boolean; p_user_id: string }; Returns: undefined }
      hr_working_days: { Args: { p_end: string; p_start: string }; Returns: number }
      project_task_counts: {
        Args: { p_project_ids: string[] }
        Returns: { completed: number; project_id: string; total: number }[]
      }
      retry_client_report: { Args: { p_report_id: string }; Returns: string }
      retry_scheduled_job: { Args: { p_job: string }; Returns: number }
      review_client_report: {
        Args: { p_mark_reviewed: boolean; p_priorities_note: string; p_report_id: string; p_updates_note: string }
        Returns: undefined
      }
      save_push_subscription: {
        Args: { p_auth: string; p_endpoint: string; p_p256dh: string; p_user_agent?: string }
        Returns: undefined
      }
      save_client_report_settings: {
        Args: {
          p_client_id: string
          p_first_period_start: string
          p_frequency_days: number
          p_is_active: boolean
          p_recipient_email?: string
          p_report_format: string
        }
        Returns: undefined
      }
      log_app_error: {
        Args: { p_code: string; p_digest?: string; p_kind: string; p_message: string; p_route: string }
        Returns: undefined
      }
      scheduled_job_health: {
        Args: never
        Returns: {
          active: boolean
          failures_24h: number
          job_name: string
          last_message: string
          last_run_at: string
          last_status: string
          runs_24h: number
          schedule: string
        }[]
      }
      system_diagnostics: { Args: never; Returns: Json }
      set_client_report_delivery: {
        Args: { p_auto_delivery: boolean; p_authorize_recipient: boolean; p_client_id: string }
        Returns: undefined
      }
      set_task_assignees: {
        Args: { p_primary_id?: string; p_task_id: string; p_user_ids: string[] }
        Returns: undefined
      }
      submit_evening_report: {
        Args: {
          p_accomplishments?: string
          p_blockers?: string
          p_linked_task_ids?: string[]
          p_tomorrow_plan?: string
          p_total_hours?: number
          p_work_remaining?: string
          p_workspace_id: string
        }
        Returns: string
      }
      submit_morning_plan: {
        Args: {
          p_notes?: string
          p_planned_task_ids?: string[]
          p_workspace_id: string
        }
        Returns: string
      }
    }
    Enums: {
      activity_action:
        | "TASK_CREATED"
        | "TASK_UPDATED"
        | "TASK_ASSIGNED"
        | "TASK_UNASSIGNED"
        | "TASK_REASSIGNED"
        | "STATUS_CHANGED"
        | "PRIORITY_CHANGED"
        | "PROGRESS_CHANGED"
        | "DUE_DATE_CHANGED"
        | "TASK_COMPLETED"
        | "COMMENT_ADDED"
        | "ATTACHMENT_UPLOADED"
        | "PROJECT_CREATED"
        | "PROJECT_UPDATED"
        | "PROJECT_STATUS_CHANGED"
        | "TASK_SCHEDULED"
        | "TASK_DELETED"
        | "PROJECT_DELETED"
        | "CLIENT_CREATED"
        | "CLIENT_UPDATED"
        | "CLIENT_DELETED"
        | "MEMBER_ADDED"
        | "MEMBER_REMOVED"
        | "MEMBER_PERMISSION_CHANGED"
        | "EMPLOYEE_ROLE_CHANGED"
        | "EMPLOYEE_DEACTIVATED"
        | "EMPLOYEE_REACTIVATED"
        | "EMPLOYEE_UPDATED"
        | "WORKSPACE_CREATED"
        | "WORKSPACE_UPDATED"
        | "COLLABORATOR_ADDED"
        | "COLLABORATOR_REMOVED"
      dependency_type:
        | "FINISH_TO_START"
        | "START_TO_START"
        | "FINISH_TO_FINISH"
        | "START_TO_FINISH"
      hr_leave_status:
        | "PENDING"
        | "APPROVED"
        | "REJECTED"
        | "CANCELLED"
      hr_leave_type:
        | "CL"
        | "LWP"
        | "WFH"
      hr_work_mode: "OFFICE" | "REMOTE" | "HYBRID"
      notification_type:
        | "TASK_ASSIGNED"
        | "TASK_UNASSIGNED"
        | "TASK_DUE_SOON"
        | "TASK_OVERDUE"
        | "TASK_COMMENT"
        | "TASK_STATUS_CHANGED"
        | "TASK_COMPLETED"
        | "PROJECT_UPDATED"
        | "MENTION"
        | "SYSTEM"
        | "MEETING_SCHEDULED"
        | "MEETING_UPDATED"
        | "MEETING_CANCELLED"
        | "LEAVE_SUBMITTED"
        | "LEAVE_DECIDED"
        | "REPORT_REMINDER"
      priority_level: "LOW" | "MEDIUM" | "HIGH" | "URGENT"
      publish_destination: "WEBSITE" | "INSTAGRAM" | "FACEBOOK" | "YOUTUBE" | "LINKEDIN" | "TWITTER"
      project_status:
        | "PLANNING"
        | "ACTIVE"
        | "ON_HOLD"
        | "COMPLETED"
        | "ARCHIVED"
      recurrence_type:
        | "ONE_TIME"
        | "DAILY"
        | "WEEKDAYS"
        | "WEEKLY"
        | "CUSTOM_WEEKDAYS"
        | "MONTHLY"
      recurring_schedule_status: "ACTIVE" | "PAUSED" | "STOPPED"
      task_status:
        | "TODO"
        | "IN_PROGRESS"
        | "IN_REVIEW"
        | "BLOCKED"
        | "COMPLETED"
        | "CANCELLED"
      task_type:
        | "TASK"
        | "BUG"
        | "FEATURE"
        | "CONTENT"
        | "DESIGN"
        | "DEVELOPMENT"
        | "SEO"
        | "MARKETING"
        | "MEETING"
        | "OTHER"
      user_role: "SUPER_ADMIN" | "OPERATIONAL_MANAGER" | "ADMIN" | "INDIVIDUAL" | "DEVELOPER"
      workflow_stage_kind: "WRITING" | "CREATIVE" | "REVIEW" | "PUBLISHING" | "OTHER"
      workflow_type: "NONE" | "NEWS" | "CREATIVE" | "DIGITAL"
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
      activity_action: [
        "TASK_CREATED",
        "TASK_UPDATED",
        "TASK_ASSIGNED",
        "TASK_UNASSIGNED",
        "TASK_REASSIGNED",
        "STATUS_CHANGED",
        "PRIORITY_CHANGED",
        "PROGRESS_CHANGED",
        "DUE_DATE_CHANGED",
        "TASK_COMPLETED",
        "COMMENT_ADDED",
        "ATTACHMENT_UPLOADED",
        "PROJECT_CREATED",
        "PROJECT_UPDATED",
        "PROJECT_STATUS_CHANGED",
        "TASK_SCHEDULED",
        "TASK_DELETED",
        "PROJECT_DELETED",
        "CLIENT_CREATED",
        "CLIENT_UPDATED",
        "CLIENT_DELETED",
        "MEMBER_ADDED",
        "MEMBER_REMOVED",
        "MEMBER_PERMISSION_CHANGED",
        "EMPLOYEE_ROLE_CHANGED",
        "EMPLOYEE_DEACTIVATED",
        "EMPLOYEE_REACTIVATED",
        "EMPLOYEE_UPDATED",
        "WORKSPACE_CREATED",
        "WORKSPACE_UPDATED",
        "COLLABORATOR_ADDED",
        "COLLABORATOR_REMOVED",
      ],
      dependency_type: [
        "FINISH_TO_START",
        "START_TO_START",
        "FINISH_TO_FINISH",
        "START_TO_FINISH",
      ],
      hr_leave_status: ["PENDING", "APPROVED", "REJECTED", "CANCELLED"],
      hr_leave_type: ["CL", "LWP", "WFH"],
      hr_work_mode: ["OFFICE", "REMOTE", "HYBRID"],
      notification_type: [
        "TASK_ASSIGNED",
        "TASK_UNASSIGNED",
        "TASK_DUE_SOON",
        "TASK_OVERDUE",
        "TASK_COMMENT",
        "TASK_STATUS_CHANGED",
        "TASK_COMPLETED",
        "PROJECT_UPDATED",
        "MENTION",
        "SYSTEM",
        "MEETING_SCHEDULED",
        "MEETING_UPDATED",
        "MEETING_CANCELLED",
        "LEAVE_SUBMITTED",
        "LEAVE_DECIDED",
        "REPORT_REMINDER",
      ],
      priority_level: ["LOW", "MEDIUM", "HIGH", "URGENT"],
      publish_destination: ["WEBSITE", "INSTAGRAM", "FACEBOOK", "YOUTUBE", "LINKEDIN", "TWITTER"],
      project_status: [
        "PLANNING",
        "ACTIVE",
        "ON_HOLD",
        "COMPLETED",
        "ARCHIVED",
      ],
      recurrence_type: [
        "ONE_TIME",
        "DAILY",
        "WEEKDAYS",
        "WEEKLY",
        "CUSTOM_WEEKDAYS",
        "MONTHLY",
      ],
      recurring_schedule_status: ["ACTIVE", "PAUSED", "STOPPED"],
      task_status: [
        "TODO",
        "IN_PROGRESS",
        "IN_REVIEW",
        "BLOCKED",
        "COMPLETED",
        "CANCELLED",
      ],
      task_type: [
        "TASK",
        "BUG",
        "FEATURE",
        "CONTENT",
        "DESIGN",
        "DEVELOPMENT",
        "SEO",
        "MARKETING",
        "MEETING",
        "OTHER",
      ],
      user_role: ["SUPER_ADMIN", "OPERATIONAL_MANAGER", "ADMIN", "INDIVIDUAL", "DEVELOPER"],
      workflow_stage_kind: ["WRITING", "CREATIVE", "REVIEW", "PUBLISHING", "OTHER"],
      workflow_type: ["NONE", "NEWS", "CREATIVE", "DIGITAL"],
    },
  },
} as const
