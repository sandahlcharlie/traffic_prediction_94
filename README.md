# traffic_prediction_94

STAT 411 project. We're forecasting daily westbound I-94 traffic between Saint Paul and Minneapolis for every day of 2025. We train on 2022-2024 and the forecast origin is 12/31/2024. MAPE is what we get graded on, with RMSE second.

**Where we're at:** data, EDA, models, validation and the 2025 forecast are all done in `STAT411-01 Project.Rmd`. The forecast CSV is in `output/`. We still need the report and the peer reviews.

## Files

```
STAT411-01 Project.Rmd     the main thing, knit this - it takes like 10-40 minutes for the first run until it caches, then its fast.
output/forecast_2025.csv   what we submit (date, forecast, 365 rows), the Rmd writes it
data/raw/                  traffic csv and the MSP weather xlsx
R/                         old preliminary scripts, the Rmd replaces these
data/processed/, figures/, output/eda_*, output/validation_accuracy.csv
                           outputs from the old scripts
```

## Running it

Open the repo folder in whatever correct working directory. Reqiured packages: lubridate, almanac, forecast, readxl, dplyr and ggplot2. Then knit the Rmd.

The first knit takes a while, somewhere around 10-40 min. The K search and the backtest fit a lot of seasonal ARIMA models. Those chunks are cached so after that it's fast, but the cache resets any time the Rmd is edited, so a full rerun happens after every change. The cache folder is in .gitignore.

## What changed from last rmd

- **We don't drop the NA days** If you drop rows and then do `ts(..., frequency = 7)`, the week gets shifted one day after every gap. With 25 gaps a lot of Mondays were getting treated like Sundays. Now `trafficFullData` keeps every day and `Arima()` just skips the NAs, so there's no imputing and nothing from the validation period leaks in. `trafficCleanData` is still there, but only for plots and tables.
- **log(traffic)** and use exp() to get back to vehicle counts. That gives a median forecast, which is better for MAPE.
- **Month dummies got swapped for Fourier terms** (sin/cos pairs over 365.25 days, K = 8). The yearly curve is smooth and it just keeps going into 2025.
- **The one federal holiday flag is now 14 separate holidays**, using observed dates (Sat goes to Fri, Sun goes to Mon). The effects are really different from each other. MLK is about -9% and Thanksgiving is about -41%.
- **`makeCalendar(dates)`** makes all the calendar and holiday columns, so 2025 gets the same columns as the training data.
- **Weather is in the model now:** snowfall, `snowLag1` (yesterday's snow) and `coldDay` (low of -10F or colder).

## Final model

Regression on log(traffic) with ARIMA(0,1,2)(1,0,1)[7] errors.

- **Predictors:** day of week, Fourier K = 8, the 14 holidays, snowfall, snowLag1 and coldDay.
- **No trend term.** The d = 1 errors act like a level that moves on its own. A straight-line trend overshot because it kept projecting the big 2022 to 2023 jump after COVID.
- **Seasonal terms at lag 7** pick up the weekly pattern slowly changing over time.
- **2025 weather.** We don't know it, so we use the average for that time of year from 2020-2024 (smoothed +/- 15 days). We never use the real 2025 weather.
- **Residuals.** Ljung-Box at lag 28 gives p = 0.71 on all 1,071 residuals. We don't use checkresiduals() because it quietly throws out everything except the longest run without NAs.

## Validation

There are five forecast origins: 6/30/23, 9/30/23, 12/31/23, 3/31/24 and 6/30/24. At each one we refit everything, forecast up to 365 days out and only score the days we have data for.

| Model | Mean MAPE | Mean RMSE | Worst MAPE |
|---|---:|---:|---:|
| **Reg + seasonal ARIMA errors + weather (final)** | **4.74** | **4,414** | **4.99** |
| Reg + ARIMA errors, no trend | 4.87 | 4,617 | 5.60 |
| Regression, independent errors, trend | 5.64 | 5,105 | 6.07 |
| Reg + ARMA errors, trend | 5.73 | 5,183 | 6.18 |
| Seasonal naive (same weekday 364 days back) | 7.01 | 7,934 | 7.53 |

The seasonal naive goes back 728 days when the horizon is over 364 days, so it never uses anything after the origin.

## 2025 forecast

- About 72.1k a day on average, pretty much flat from 2024 (73.1k).
- The 95% intervals go from about 21% wide in January to about 29% by December.
- The lowest days are Christmas, Thanksgiving, July 4, New Year's, Memorial Day and winter Sundays.

## Still to do

- [ ] Decide if we delete the old `R/` scripts and their outputs or keep them for reference. The Rmd doesn't use any of it.
- [ ] Write the report.
- [ ] Peer review forms.
