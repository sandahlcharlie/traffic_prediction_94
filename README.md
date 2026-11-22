# traffic_prediction_94

STAT 411 course project: forecasting daily westbound I-94 traffic (Saint Paul–Minneapolis) for every day of 2025, from a 2024-12-31 origin. Training data runs 2022-01-01 to 2024-12-31. Grading uses **MAPE** first, with RMSE as a secondary measure.

> **Status: preliminary.** The data cleaning, exploratory analysis and a first validation pass are done. The model choice, backtesting design and final forecast are still open for discussion.

## Layout

```
data/raw/         original files (traffic CSV, MSP airport weather xlsx)
data/processed/   cleaned daily data + 2025 calendar (created by 01)
R/01_clean_data.R          merge traffic + weather, holiday/calendar predictors
R/02_eda.R                 exploratory plots and tables
R/03_baseline_validation.R seasonal naive benchmarks + first-pass models
figures/          plots (eda_*, val_*)
output/           summary tables (csv)
```

Run the scripts in order from the repo root, for example `Rscript R/01_clean_data.R`. The packages needed are `forecast`, `dplyr`, `ggplot2`, `lubridate`, `timeDate` and `readxl`.

## Data notes

- **Traffic:** 1,096 days with 25 missing (15 in 2022, 4 in 2023, 6 in 2024), which matches the brief. The missing days include the DST spring-forward day in all three years (2022-03-13, 2023-03-12, 2024-03-10), which suggests the counter drops incomplete 23-hour days.
- **Weather:** MSP airport data covers 2020-01-01 to 2024-12-31. The only special code present is `T` (trace), which is set to 0 and flagged in `precip_trace` and `snow_trace`. There are no `M` (missing) values.
- **Missing-data treatment so far:** none needed for the ARIMA-error models. `forecast::Arima` handles NAs in the response through the Kalman filter, so no imputation (and no leakage from validation data). The seasonal naive benchmark falls back to 371 days and then 357 days back when the day 364 days earlier is missing.
- **Holidays:** these are built from `timeDate` using observed dates. They are New Year's, MLK, Presidents Day, Memorial Day, Juneteenth, July 4, Labor Day, Thanksgiving and the Friday after, Christmas Eve, Christmas, the 12/26–12/31 week, and New Year's Eve.

## Exploratory findings

| Pattern | Finding |
|---|---|
| Day of week | Monday is about 71k, Tuesday to Friday rise from 75k to 77k, Saturday is about 64k and Sunday about 55k. This is the largest single effect. |
| Year-over-year | Annual means are 65.3k (2022), 70.6k (2023) and 73.1k (2024), growth of +8.2% and then +3.6%. Growth is slowing, likely post-COVID recovery levelling off. |
| Annual seasonality | Traffic is lowest in December and January, and rises through spring to a summer and fall plateau. |
| Holidays | Thanksgiving, July 4 and Christmas run at about 57% of a normal day. Memorial Day is about 64%, and New Year's Day and Labor Day about 71%. MLK and Presidents Day are only about 87–89%. The Thanksgiving weekend is normal (ratio about 1.0), so it was dropped. |
| Weather | After removing calendar effects, **snowfall** has the strongest association (about −4.5% per inch). Every one of the largest unexplained drops is a snowstorm, for example 2023-02-22/23 (−66% on 6.5 inches) and 2024-03-24 (8.2 inches). The Dec 22–23 2022 deep freeze (−11 to −12°F) is another. |
| Autocorrelation | Residuals from a calendar-only model have lag-1 ACF of about 0.48 plus small spikes near lags 12–14 and 50. This supports regression with ARIMA errors rather than plain OLS. |

A calendar-only OLS on log(traffic) (weekday, month, year and holidays) gives R² = 0.79.

## Preliminary validation (train 2022–2023, forecast all of 2024)

This setup mirrors the real task: a full-year horizon from a December 31 origin. All models are fitted on log(traffic).

| Model | RMSE | MAPE (%) |
|---|---:|---:|
| Seasonal naive, weekly (repeat last week) | 18,403 | 21.11 |
| Seasonal naive, annual (same weekday, 364 days earlier) | 8,158 | 6.99 |
| M1: weekday + Fourier(K=4) + holidays + linear trend, ARIMA(1,0,1) errors | 5,588 | 6.17 |
| **M2: same as M1 without the trend, ARIMA(3,1,1) errors** | **4,421** | **4.48** |
| M3: M1 + snowfall and min temperature (2020–23 day-of-year climatology used for 2024) | 5,532 | 6.01 |

Takeaways:
- The **annual (lag-364) seasonal naive** is the sensible benchmark for a 365-day horizon. Repeating the last week (Christmas week) fails badly.
- The **linear trend overshoots**, because the steep 2022→2023 growth extrapolates too far. M2 lets differenced errors act as a local level instead. This is the main open question for 2025.
- Weather from **climatology** helps only a little in validation, because expected snowfall cannot predict specific storms. It does help explain past data and would likely improve the fit and diagnostics.
- Ljung-Box tests (lag 28, on all 711 non-missing training residuals) pass for M1 (p = 0.27) and M2 (p = 0.19). **Note:** `forecast::checkresiduals()` silently keeps only the longest stretch without missing days (144 of 711 residuals here), so the script runs `Box.test()` and `Acf(na.action = na.pass)` directly instead.
- Residuals are heavy-tailed: the snowstorm days are large negative outliers. As a result, normal-theory prediction intervals will be too narrow on bad-weather days and a bit too wide on normal days.

## Open questions and next steps

1. **Trend handling:** try a damped or piecewise trend, a year factor, or the M2 approach (d=1). M2's prediction intervals widen quickly, so check whether they are reasonable.
2. **Backtesting:** add more origins, for example a rolling origin through 2023–2024, rather than relying on one 2024 holdout.
3. **Weather:** test whether including actual weather in training while forecasting with climatology still helps. Snow-day probabilities are an alternative.
4. **Extra holiday effects:** the day after July 4 (2024-07-05 was low), Easter weekend, the State Fair (late August), and school calendar effects.
5. **Fourier terms:** tune K for the annual terms, using AICc and the validation results.
6. **Back-transformation:** check whether a bias adjustment (mean rather than median) helps RMSE without hurting MAPE.
7. Write the final model fit on 2022–2024, the 2025 forecast CSV (`date`, `forecast`, 365 rows) and the R Markdown report.
