
-- ATS Office Management
-- Migration 002: extend existing client and task fields.
-- Additive migration: does not delete existing records.

BEGIN;

-- 1. Extend existing client information
ALTER TABLE public.clients
ADD COLUMN IF NOT EXISTS pan text,
ADD COLUMN IF NOT EXISTS person text,
ADD COLUMN IF NOT EXISTS business_type text,
ADD COLUMN IF NOT EXISTS services text,
ADD COLUMN IF NOT EXISTS vat text,
ADD COLUMN IF NOT EXISTS ird_user text,
ADD COLUMN IF NOT EXISTS ird_credential_note text,
ADD COLUMN IF NOT EXISTS ocr_user text,
ADD COLUMN IF NOT EXISTS ocr_credential_note text,
ADD COLUMN IF NOT EXISTS tax_due date,
ADD COLUMN IF NOT EXISTS loan_due date,
ADD COLUMN IF NOT EXISTS vat_upto text,
ADD COLUMN IF NOT EXISTS ocr_upto text,
ADD COLUMN IF NOT EXISTS tax_upto text,
ADD COLUMN IF NOT EXISTS tds_upto text;

-- 2. Extend existing task information
ALTER TABLE public.tasks
ADD COLUMN IF NOT EXISTS workflow_status text,
ADD COLUMN IF NOT EXISTS notes text;

-- Preserve the old task status while mapping it
-- to the new user-facing workflow status.
UPDATE public.tasks
SET workflow_status = CASE
  WHEN status::text = 'completed' THEN 'Done'
  WHEN status::text = 'running' THEN 'In progress'
  ELSE 'Not started'
END
WHERE workflow_status IS NULL OR workflow_status = '';

ALTER TABLE public.tasks
ALTER COLUMN workflow_status SET DEFAULT 'Not started',
ALTER COLUMN workflow_status SET NOT NULL;

-- Allow only statuses used by the existing HTML form.
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_constraint
    WHERE conname = 'tasks_workflow_status_check'
      AND conrelid = 'public.tasks'::regclass
  ) THEN
    ALTER TABLE public.tasks
    ADD CONSTRAINT tasks_workflow_status_check
    CHECK (
      workflow_status IN (
        'Not started',
        'In progress',
        'Waiting for client',
        'In review',
        'Done'
      )
    );
  END IF;
END $$;

-- 3. Add additional staff profile fields
ALTER TABLE public.profiles
ADD COLUMN IF NOT EXISTS phone text,
ADD COLUMN IF NOT EXISTS department text,
ADD COLUMN IF NOT EXISTS job_title text,
ADD COLUMN IF NOT EXISTS joined_on date;

-- 4. Create direct client-to-staff assignments
CREATE TABLE IF NOT EXISTS public.client_assignments (
  client_id uuid NOT NULL
    REFERENCES public.clients(id) ON DELETE CASCADE,
  staff_id uuid NOT NULL
    REFERENCES public.profiles(id) ON DELETE RESTRICT,
  assigned_by uuid NOT NULL
    REFERENCES public.profiles(id),
  assigned_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (client_id, staff_id)
);

CREATE INDEX IF NOT EXISTS idx_client_assignments_staff
ON public.client_assignments(staff_id);

ALTER TABLE public.client_assignments
ENABLE ROW LEVEL SECURITY;

-- Admin can manage client assignments.
DROP POLICY IF EXISTS client_assignments_select
ON public.client_assignments;

CREATE POLICY client_assignments_select
ON public.client_assignments
FOR SELECT TO authenticated
USING (
  public.is_admin() OR staff_id = auth.uid()
);

DROP POLICY IF EXISTS client_assignments_admin_manage
ON public.client_assignments;

CREATE POLICY client_assignments_admin_manage
ON public.client_assignments
FOR ALL TO authenticated
USING (public.is_admin())
WITH CHECK (public.is_admin());

-- 5. Allow client access through direct assignment
-- or an assigned task.
CREATE OR REPLACE FUNCTION public.can_access_client(
  target_client uuid
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT public.is_admin()
  OR EXISTS (
    SELECT 1
    FROM public.client_assignments ca
    WHERE ca.client_id = target_client
      AND ca.staff_id = auth.uid()
  )
  OR EXISTS (
    SELECT 1
    FROM public.tasks t
    JOIN public.task_assignees ta
      ON ta.task_id = t.id
    WHERE t.client_id = target_client
      AND ta.staff_id = auth.uid()
  );
$$;

COMMIT;
