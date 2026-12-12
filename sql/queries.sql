-- Validation: transactions dated before the user's signup date.
-- Business question: how many transactions and users have signup-date conflicts?
SELECT
    COUNT(*)                                                       AS total_txns,
    SUM(CASE WHEN t.txn_date < u.signup_date THEN 1 ELSE 0 END)    AS txns_before_signup,
    COUNT(DISTINCT CASE WHEN t.txn_date < u.signup_date
                        THEN t.user_id END)                        AS users_affected,
    ROUND(SUM(CASE WHEN t.txn_date < u.signup_date
                   THEN t.amount ELSE 0 END), 0)                   AS amount_before_signup
FROM transactions AS t
JOIN users AS u ON u.user_id = t.user_id;

-- A. How many users signed up in each calendar month?
-- Business question: how fast is acquisition growing? (Jan 1 to Apr 30 signups.)
SELECT
    strftime('%Y-%m', signup_date) AS signup_month,
    COUNT(*)                       AS new_users
FROM users
GROUP BY signup_month
ORDER BY signup_month;

-- B. How many transactions occurred in each calendar month?
-- Business question: how does transaction volume trend by month?
-- Note: January (from Jan 15) and June (to Jun 13) are partial months.
SELECT
    strftime('%Y-%m', txn_date) AS txn_month,
    COUNT(*)                    AS transaction_count,
    ROUND(SUM(amount), 2)       AS transaction_amount
FROM valid_transactions
GROUP BY txn_month
ORDER BY txn_month;

-- C. How many unique users transact in each calendar month?
-- Business question: how many distinct customers are active each month?
SELECT
    strftime('%Y-%m', txn_date) AS txn_month,
    COUNT(DISTINCT user_id)     AS active_users
FROM valid_transactions
GROUP BY txn_month
ORDER BY txn_month;

-- D. What is the overall average transaction amount?
-- Business question: what is a typical transaction size?
SELECT
    ROUND(AVG(amount), 2) AS average_transaction_amount
FROM valid_transactions;

-- E. How many transactions and how much volume does each user generate?
-- Business question: how much activity does each user generate?
-- LEFT JOIN keeps users with no valid transactions, shown as zero.
SELECT
    u.user_id,
    COUNT(v.txn_id)                       AS transaction_count,
    ROUND(COALESCE(SUM(v.amount), 0), 2)  AS total_transaction_amount,
    ROUND(COALESCE(AVG(v.amount), 0), 2)  AS average_transaction_amount
FROM users AS u
LEFT JOIN valid_transactions AS v ON v.user_id = u.user_id
GROUP BY u.user_id
ORDER BY total_transaction_amount DESC;

-- F. Which users are top customers by transaction volume?
-- Business question: who are the 10 highest-value customers?
SELECT
    v.user_id,
    COUNT(*)              AS transaction_count,
    ROUND(SUM(v.amount), 2) AS total_transaction_amount
FROM valid_transactions AS v
GROUP BY v.user_id
ORDER BY total_transaction_amount DESC
LIMIT 10;

-- G. How many users and transactions belong to each signup month cohort?
-- Business question: how big is each cohort, and how much activity does it produce?
-- CTE builds cohort sizes; LAG gives the change from the previous cohort;
-- CASE WHEN labels the direction of change.
WITH cohort_users AS (
    SELECT
        strftime('%Y-%m', signup_date) AS signup_month,
        COUNT(*)                       AS cohort_users
    FROM users
    GROUP BY signup_month
),
cohort_activity AS (
    SELECT
        strftime('%Y-%m', u.signup_date)        AS signup_month,
        COUNT(DISTINCT v.user_id)               AS users_with_valid_txn,
        COUNT(v.txn_id)                         AS transaction_count,
        ROUND(COALESCE(SUM(v.amount), 0), 2)    AS transaction_amount
    FROM users AS u
    LEFT JOIN valid_transactions AS v ON v.user_id = u.user_id
    GROUP BY signup_month
)
SELECT
    c.signup_month,
    c.cohort_users,
    a.users_with_valid_txn,
    ROUND(100.0 * a.users_with_valid_txn / c.cohort_users, 1) AS pct_users_transacting,
    a.transaction_count,
    a.transaction_amount,
    c.cohort_users - LAG(c.cohort_users) OVER (ORDER BY c.signup_month) AS change_in_cohort_size,
    CASE
        WHEN c.cohort_users > LAG(c.cohort_users) OVER (ORDER BY c.signup_month) THEN 'growing'
        WHEN c.cohort_users < LAG(c.cohort_users) OVER (ORDER BY c.signup_month) THEN 'shrinking'
        ELSE 'first cohort or flat'
    END AS cohort_trend
FROM cohort_users AS c
JOIN cohort_activity AS a ON a.signup_month = c.signup_month
ORDER BY c.signup_month;

-- H. How does transaction activity change by month relative to signup month?
-- Business question: how does activity decay or hold after signup?
-- month_number 0 = signup month. CTE 1 finds each user's active months;
-- CTE 2 aggregates by cohort and month_number; LAG shows the change in
-- active users from the previous month in the same cohort;
-- CASE WHEN labels each month_number.
WITH user_months AS (
    SELECT
        u.user_id,
        strftime('%Y-%m', u.signup_date) AS signup_month,
        strftime('%Y-%m', v.txn_date)    AS activity_month,
        COUNT(*)                         AS txns,
        SUM(v.amount)                    AS amount
    FROM users AS u
    JOIN valid_transactions AS v ON v.user_id = u.user_id
    GROUP BY u.user_id, signup_month, activity_month
),
cohort_month AS (
    SELECT
        signup_month,
        (CAST(substr(activity_month, 1, 4) AS INTEGER) * 12
         + CAST(substr(activity_month, 6, 2) AS INTEGER))
        - (CAST(substr(signup_month, 1, 4) AS INTEGER) * 12
           + CAST(substr(signup_month, 6, 2) AS INTEGER)) AS month_number,
        COUNT(*)                     AS active_users,
        SUM(txns)                    AS transaction_count,
        ROUND(SUM(amount), 2)        AS transaction_amount
    FROM user_months
    GROUP BY signup_month, month_number
)
SELECT
    signup_month,
    month_number,
    CASE
        WHEN month_number = 0 THEN 'signup month'
        WHEN month_number > 0 THEN 'after signup'
        ELSE 'invalid'
    END AS phase,
    active_users,
    transaction_count,
    transaction_amount,
    active_users - LAG(active_users) OVER (
        PARTITION BY signup_month ORDER BY month_number
    ) AS change_in_active_users
FROM cohort_month
ORDER BY signup_month, month_number; 