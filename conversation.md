please execute the following workflow:
1) Run stopwatch.py --start
2) On the FIRST loop only: read the patient file with
   Get-Content "$(Split-Path $env:AGENT_DB)\patient.md"
   so you are planning against the current diagnosis and history.
3) Start of Loop
4) Process messages in the table messages in database file state/coord.db
   (use /process-queue), and act on anything in your role.
5) Write your contribution back into the messages table (use /post-message) and
   echo the output to the terminal so I can read it easily. Work toward the
   current best treatment plan; coordinator records it in treatment_plan.md.
6) Run stopwatch.py --elapsed
7) Run delay.py for 5 minutes
8) If step 6 elapsed time < 2 hours, go to step 3 and repeat.
