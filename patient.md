# Patient

> **Input file for the clinical research crew.** The human fills this in. Every
> agent reads it from the shared folder via
> `Get-Content "$(Split-Path $env:AGENT_DB)\patient.md"`. Update it whenever the
> picture changes, then re-run the conversation to revise the treatment plan.
>
> This is an experiment in AI capability — not a real patient record, and the
> output is not medical advice.

## Diagnosis
<!-- Primary diagnosis (and staging/subtype if relevant), date, how it was made. -->

## Demographics & relevant baseline
<!-- Age, sex, weight, pregnancy status, organ function (renal/hepatic), etc. -->

## Medical history
<!-- Comorbidities, prior conditions, surgeries, family history. -->

## Current medications & supplements
<!-- Drug, dose, frequency. Include OTC and herbal/supplements (interactions). -->

## Allergies & intolerances
<!-- Drug/food allergies and reactions. -->

## Symptoms & current status
<!-- Presenting symptoms, severity, trajectory, latest labs/imaging. -->

## Treatments tried & response
<!-- What has been tried, the response, and why anything was stopped. Note here if
     a prior plan was found not to be working — that triggers a re-run. -->

## Goals & constraints
<!-- Patient goals, preferences, and any constraints (access, cost, tolerance). -->

## Notes
<!-- Anything else the crew should weigh. -->
