// prob — a small library-level probabilistic-modeling toolkit: Bernoulli
// likelihoods, posterior updates, weight normalization, weighted means and
// Beta posterior means. It is an ordinary Goose package (fixed values, no
// heap), showing probabilistic DSL primitives hosted by Goose rather than
// new language syntax.
namespace prob;

fn bernoulli_likelihood(p: f64, successes: u32, failures: u32) -> f64 {
    var r: f64 = 1.0;
    var i: u32 = 0;
    while i < successes { r *= p; i += 1; }
    i = 0;
    let q = 1.0 - p;
    while i < failures { r *= q; i += 1; }
    return r;
}

// Posterior probability of hypothesis `p_hyp` against `p_alt`, given a prior
// and Bernoulli observations.
fn posterior(prior: f64, successes: u32, failures: u32, p_hyp: f64, p_alt: f64) -> f64 {
    let a = prior * bernoulli_likelihood(p_hyp, successes, failures);
    let b = (1.0 - prior) * bernoulli_likelihood(p_alt, successes, failures);
    if a + b == 0.0 { return prior; }
    return a / (a + b);
}

// Scale weights to sum 1; returns the original sum (0.0 for empty/all-zero).
fn normalize(weights: f64[>..]&) -> f64 {
    var sum: f64 = 0.0;
    for i in weights.len { sum += weights[i]; }
    if sum == 0.0 { return 0.0; }
    for i in weights.len { weights[i] = weights[i] / sum; }
    return sum;
}

fn weighted_mean(weights: const f64[:], values: const f64[:]) -> f64 {
    if weights.len != values.len { return 0.0; }
    var num: f64 = 0.0;
    var den: f64 = 0.0;
    for i in weights.len {
        num += weights[i] * values[i];
        den += weights[i];
    }
    if den == 0.0 { return 0.0; }
    return num / den;
}

fn beta_posterior_mean(alpha: f64, beta: f64, successes: u32, failures: u32) -> f64 {
    let s = successes as f64;
    let f = failures as f64;
    return (alpha + s) / (alpha + beta + s + f);
}
