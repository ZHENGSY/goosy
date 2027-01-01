// Probabilistic-modeling package example: Bayesian posterior comparison,
// weight normalization and Beta posterior mean via `packages/prob`.
import prob from "../packages/prob";

fn main() {
    let post = prob::posterior(0.5, 1, 0, 0.8, 0.2);
    var weights: f64[>..] = [0.25, 0.25, 0.5];
    let values: f64[>..] = [1.0, 2.0, 4.0];
    let before = prob::weighted_mean(weights[..], values[..]);
    let sum = prob::normalize(weights);
    let after = prob::weighted_mean(weights[..], values[..]);
    let beta_mean = prob::beta_posterior_mean(2.0, 2.0, 3, 1);
    print(post, " ", before, " ", sum, " ", after, " ", beta_mean, "\n");
}
