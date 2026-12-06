# Health Tracker

Personal metabolic health and habit-tracking domain built around a four-phase progressive program (Dr. Jason Fung & Prof. Tim Spector) and ongoing maintenance.

## Language

### Program & Progression

**Program**:
The user's ongoing metabolic health journey, consisting of four progressive Phases followed by Maintenance.
_Avoid_: Plan, course, challenge

**Phase**:
One of the four progressive stages of the Program (Phases 1–4), each introducing a new Habit pillar while keeping prior pillars active; guided by a 7-day cadence but held or advanced at the user's discretion.
_Avoid_: Week (when referring to a program stage rather than a 7-day calendar period), level, stage

**Maintenance**:
The steady-state mode entered after completing all four Phases, where all four Habit pillars remain active indefinitely, with optional fresh resets or temporary focus periods.
_Avoid_: Post-program, Week 5+

**Habit**:
One of the four core metabolic practices introduced across the Program: eliminating liquid sugars, overnight fasting with zero snacking, replacing refined carbohydrates with whole foods and natural fats, and diversifying plant intake alongside daily fermented food.
_Avoid_: Rule, goal, task

### Tracking & Adherence

**Daily Check-In**:
A lightweight optional daily confirmation or override of active Habits for a calendar day—complementing signals automatically derived from logged Intake, read-only Apple Health State of Mind (`HKStateOfMind`), and optional Cravings (`Calm`/`Noticeable`/`Strong`) or a brief reflection note—distinguishing On-Target, Slip, and Unlogged days.
_Avoid_: Daily log, review

**Slip**:
A neutral, factual record of an off-plan intake or habit break—optionally carrying situational context such as travel or social dining—that informs rolling consistency over logged days without resetting progress.
_Avoid_: Failure, cheat, miss, violation

**Weekly Review**:
A saved, read-only Sunday synthesis of the completed Monday–Sunday week—covering active Habits, Slip context, Plant Species diversity, Movement, Weight Trend, and Phase readiness—written in a warm reflective companion voice grounded in Fung & Spector principles and archived by week for look-back.
_Avoid_: AI chat, weekly report, coach summary

**Nudge**:
A Phase-gated, auto-suppressed local reminder triggered only for active Habits when the corresponding action has not yet been logged, respecting quiet hours, actionable snooze, and automatic muting after repeated ignores.
_Avoid_: Push alert, alarm, nag

### Intake & Nutrition Signals

**Intake**:
A timestamped food or beverage consumption event, categorized as a Meal, Snack, or Beverage; underlying nutrition facts are recorded passively even before later Phases are active.
_Avoid_: Food log, entry, item

**Meal**:
A distinct main eating occasion (targeting 2–3 per day) carrying a whole-food versus refined-carb/ultra-processed assessment.

**Snack**:
A caloric eating occasion between Meals, recorded as a Slip once Phase 2 is active.

**Fasting Window**:
The overnight span from the final caloric Intake of one evening to the first caloric Intake of the following day, attributed to the day the fast ends under a clean-fast rule (water, black coffee, and plain tea do not break the fast), targeting 12–14 hours.
_Avoid_: Fast timer, eating window

**Plant Species**:
A canonical distinct plant food (including herbs, spices, nuts, seeds, legumes, whole grains, coffee, and tea; variants such as baby spinach and spinach deduplicate to one) counted as 1 point toward the 20–30 weekly diversity target within a Monday–Sunday calendar week.
_Avoid_: Plant point, vegetable

**Fermented Serving**:
A daily serving of live, unsweetened fermented food (such as plain yogurt, dahi, taak, kefir, kimchi, sauerkraut, or miso) tracked from Phase 4 onward.
_Avoid_: Probiotic

**Dietary Profile**:
The user's personal dietary and culinary context (such as egg-free vegetarian with Maharashtrian and Berlin staples) used to interpret dish names and plate photos accurately.
_Avoid_: Preferences, persona

**Saved Dish**:
A user's remembered version of a recurring dish—storing its canonical Plant Species and habit flags from prior edits—so repeat logs pre-fill immediately.
_Avoid_: Recipe, favorite, template

### Health Metrics & Movement

**Body Measurement**:
A timestamped physical measurement—Weight or Waist Circumference—recorded manually or imported from Apple Health; Waist Circumference is paired with static user height to derive Waist-to-Height Ratio (WHtR, with `0.50` as the visceral-fat reference threshold).
_Avoid_: Weigh-in, stat, vitals

**Weight Trend**:
The 7-day rolling trend line derived from Weight Body Measurements, presented as the primary signal ahead of individual readings to suppress day-to-day water and glycogen fluctuations.
_Avoid_: Daily weight change, weight delta

**Movement**:
A companion activity metric tracked alongside—rather than inside—the four Habit pillars, combining daily step totals and discrete workouts (walking, resistance training, cycling, or manual entries) against soft personal targets without Slip framing.
_Avoid_: Exercise habit, workout streak

