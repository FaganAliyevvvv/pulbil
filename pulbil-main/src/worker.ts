import { createClient } from '@supabase/supabase-js'
import { makeWorker } from './app.ts'

export default makeWorker(createClient)
