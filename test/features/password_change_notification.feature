@async @database @conn
Feature: Password change notification email
  As a user
  I want to receive a security email when my password changes
  So that I can take action if it was not me

  Scenario: A security notice is emailed after a successful password change
    Given I am signed in as "secure@example.com" with password "OldPassword123!"
    When I go to my profile page
    And I fill in the password form with:
      | current_password      | OldPassword123! |
      | password              | NewPassword456! |
      | password_confirmation | NewPassword456! |
    And I click "Update password"
    Then I should see "Password updated successfully"
    And a password-changed notification should be sent to "secure@example.com"

  Scenario: A security notice is emailed after a password reset
    Given a confirmed user exists with email "forgot@example.com" and password "OldPassword123!"
    When I visit "/reset"
    And I fill in "Email" with "forgot@example.com" within "#reset-password-form"
    And I click "Send reset instructions"
    Then I should receive a password reset email for "forgot@example.com"
    When I click the password reset link in the email
    And I fill in the new password form with:
      | password              | NewSecurePass456! |
      | password_confirmation | NewSecurePass456! |
    And I submit the password reset form
    Then I should see "Your password has successfully been reset"
    And a password-changed notification should be sent to "forgot@example.com"
