@async @database @conn
Feature: Password Authentication
  As a user
  I want to be able to sign up and sign in with a password
  So that I can access the platform without relying on email links

  @password_registration
  Scenario: User registers with password
    Given I am on the registration page
    When I fill in the password registration form with:
      | email                    | newuser@example.com    |
      | display_name             | New User               |
      | password                 | SuperSecret123!        |
      | password_confirmation    | SuperSecret123!        |
    And I check "I agree to the Terms of Service and Code of Conduct and acknowledge the Privacy Policy."
    And I click "Create account"
    Then I should be signed in
    And I should see "huddlz"

  @display_name_signup
  Scenario: A person replaces an advertising link before signing up
    Given I am on the registration page
    When I fill in the password registration form with:
      | email                 | name-link@example.com                |
      | display_name          | 🔥 Bonus https://bit.ly/example 🔥     |
      | password              | SuperSecret123!                      |
      | password_confirmation | SuperSecret123!                      |
    And I check "I agree to the Terms of Service and Code of Conduct and acknowledge the Privacy Policy."
    And I click "Create account"
    Then I should see "Choose a display name without links or email addresses."
    And I should not be signed in
    When I fill in "Display Name" with "Dr. Smith"
    And I click "Create account"
    Then I should be signed in

  Scenario: Registration explains a short and mismatched password
    Given I am on the registration page
    When I fill in the password registration form with:
      | email                 | friendly-password@example.com |
      | display_name          | Password Test                 |
      | password              | abc                           |
      | password_confirmation | xyz                           |
    And I click "Create account"
    Then I should see "Password must be at least 8 characters."
    And I should see "Passwords do not match."
    And I should not be signed in

  Scenario: Sign-in explains a blank password
    Given I am on the sign-in page
    When I fill in the password sign-in form with:
      | email | blank-password@example.com |
    And I submit the password sign-in form
    Then I should see "Password is required."
    And I should not be signed in

  @password_sign_in
  Scenario: User signs in with password
    Given a user exists with email "existing+password-authentication@example.com" and password "Password123!"
    And I am on the sign-in page
    When I fill in the password sign-in form with:
      | email    | existing+password-authentication@example.com |
      | password | Password123!                                 |
    And I submit the password sign-in form
    Then I should be signed in
    And I should see "huddlz"

  Scenario: User fails to sign in with wrong password
    Given a user exists with email "existing+password-authentication@example.com" and password "Password123!"
    And I am on the sign-in page
    When I fill in the password sign-in form with:
      | email    | existing+password-authentication@example.com |
      | password | WrongPassword                                |
    And I submit the password sign-in form
    Then I should see "Incorrect email or password"
    And I should not be signed in

  Scenario: User corrects a malformed sign-in email
    Given I am on the sign-in page
    When I fill in the password sign-in form with:
      | email    | not-an-email |
      | password | Password123! |
    And I submit the password sign-in form
    Then I should see "Enter a valid email address."

  Scenario: User corrects a blank sign-in email
    Given I am on the sign-in page
    When I fill in the password sign-in form with:
      | password | Password123! |
    And I submit the password sign-in form
    Then I should see "Email is required."

  Scenario: User corrects a malformed registration email
    Given I am on the registration page
    When I fill in the password registration form with:
      | email                 | not-an-email     |
      | display_name          | New User         |
      | password              | SuperSecret123!  |
      | password_confirmation | SuperSecret123!  |
    And I check "I agree to the Terms of Service and Code of Conduct and acknowledge the Privacy Policy."
    And I click "Create account"
    Then I should see "Enter a valid email address."

  Scenario: User corrects a blank registration email
    Given I am on the registration page
    When I fill in the password registration form with:
      | display_name          | New User         |
      | password              | SuperSecret123!  |
      | password_confirmation | SuperSecret123!  |
    And I check "I agree to the Terms of Service and Code of Conduct and acknowledge the Privacy Policy."
    And I click "Create account"
    Then I should see "Email is required."

  Scenario: User changes existing password
    Given I am signed in as "pwduser@example.com" with password "OldPassword123!"
    When I go to my profile page
    And I fill in the password form with:
      | current_password      | OldPassword123! |
      | password              | NewPassword123! |
      | password_confirmation | NewPassword123! |
    And I click "Update password"
    Then I should see "Password updated successfully"

  Scenario: Password changes explain a blank current password
    Given I am signed in as "blank-current@example.com" with password "OldPassword123!"
    When I go to my profile page
    And I fill in the password form with:
      | password              | NewPassword123! |
      | password_confirmation | NewPassword123! |
    And I submit the password form
    Then I should see "Current password is required."
    And the password fields should be empty

  Scenario: Failed password change clears sensitive values
    Given I am signed in as "failed-password@example.com" with password "OldPassword123!"
    When I go to my profile page
    And I fill in the password form with:
      | current_password      | WrongPassword |
      | password              | short         |
      | password_confirmation | different     |
    And I submit the password form
    Then I should see "Failed to update password. Please check the errors below."
    And the password fields should be empty

  Scenario: User requests password reset
    Given a user exists with email "forgetful@example.com" and password "ForgottenPassword123!"
    And I am on the sign-in page
    When I visit "/reset"
    And I fill in "Email" with "forgetful@example.com" within "#reset-password-form"
    And I click "Send reset instructions"
    Then I should see "If an account exists for that email, you will receive password reset instructions shortly."

  Scenario: User corrects a malformed password-reset email
    When I visit "/reset"
    And I fill in "Email" with "not-an-email" within "#reset-password-form"
    And I click "Send reset instructions"
    Then I should see "Enter a valid email address."

  Scenario: User corrects a blank password-reset email
    When I visit "/reset"
    And I click "Send reset instructions"
    Then I should see "Email is required."

  Scenario: Password reset does not reveal a nonexistent account
    When I visit "/reset"
    And I fill in "Email" with "missing@example.com" within "#reset-password-form"
    And I click "Send reset instructions"
    Then I should see "If an account exists for that email, you will receive password reset instructions shortly."

  Scenario: User completes password reset via email link
    Given a confirmed user exists with email "reset@example.com" and password "OldPassword123!"
    When I visit "/reset"
    And I fill in "Email" with "reset@example.com" within "#reset-password-form"
    And I click "Send reset instructions"
    Then I should receive a password reset email for "reset@example.com"
    When I click the password reset link in the email
    Then I should be on the password reset confirmation page
    When I fill in the new password form with:
      | password              | NewSecurePass456! |
      | password_confirmation | NewSecurePass456! |
    And I submit the password reset form
    Then I should see "Your password has successfully been reset"

  Scenario: User can sign in with new password after reset
    Given a confirmed user exists with email "resetpwd@example.com" and password "OldPassword123!"
    When I visit "/reset"
    And I fill in "Email" with "resetpwd@example.com" within "#reset-password-form"
    And I click "Send reset instructions"
    Then I should receive a password reset email for "resetpwd@example.com"
    When I click the password reset link in the email
    And I fill in the new password form with:
      | password              | NewSecurePass456! |
      | password_confirmation | NewSecurePass456! |
    And I submit the password reset form
    Then I should see "Your password has successfully been reset"
    And I should be signed in
    When I visit "/agenda"
    And I sign out and sign in again as "resetpwd@example.com" with password "NewSecurePass456!"
    Then I should be signed in

  Scenario: User visits password reset with invalid token
    When I visit "/reset/invalid-token-here"
    Then I should see "This password reset link is invalid or has expired"

  Scenario Outline: Password reset requires a link issued for resetting a password
    When I open a password reset link containing my "<purpose>" token
    Then I should see "This password reset link is invalid or has expired"
    And I should not see "Set a new password"

    Examples:
      | purpose            |
      | sign-in            |
      | email confirmation |

  Scenario: User can access authentication pages
    Given I am on the sign-in page
    Then I should see the password sign-in form
    When I am on the registration page
    Then I should see the password registration form
